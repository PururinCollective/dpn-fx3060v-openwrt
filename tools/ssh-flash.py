#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only

"""Install a DPN-FX3060V factory image over SSH from the stock shell.

The stock firmware V2.0.6 and later verifies an RSA-2048 signature on the
image uploaded through the web GUI and rejects any image that is not signed
by D-Link. The stock shell does not run that check. This tool logs in over
SSH, copies the image to the router, runs the same "fwu.sh <bank> <image>"
that the web upgrade runs, sets the trial boot, and reboots. It installs the
patched V2.0.6 image produced by tools/patch-stock-sig.sh, or any other
DPN-FX3060V factory image (the NijikaWrt -factory.bin included).

The image always goes to the inactive bank; the running firmware is never
overwritten.

Secure Shell (SSH) must be enabled on the router first. On the stock GUI:
Advance -> Remote Access -> Secure Shell(SSH), tick the LAN box and Apply
Changes (the DPN-FX3060V V2.0.6 default has SSH on for the LAN).

Auto login: the default account is "tmadmin" with the password "Adm@XXXX",
where XXXX is the last four hexadecimal digits of the router's MAC address in
upper case. The tool reads the MAC from the local ARP table (arp -a) for the
router's IP address. For the example

    anime4000@pururin-re:~$ arp -a
    ? (192.168.0.1) at 40:86:cb:76:7e:45 [ether] on enp4s0

the last four digits are 7E45, so the password is "Adm@7E45". When the
"tmadmin" login fails, the stock password has been changed: the tool reports
this and asks for the password.

Requirements: python3 and paramiko (pip install paramiko). The router needs
"curl", which the stock firmware has; the tool serves the image over HTTP on
the LAN for the router to fetch.

Usage:
    tools/ssh-flash.py --image DPN-FX3060V_V2.0.6_unlocked.bin
    tools/ssh-flash.py --image <image> --host 192.168.0.1 --user tmadmin
"""

import argparse
import getpass
import hashlib
import http.server
import os
import re
import socket
import subprocess
import sys
import threading
import time

DEFAULT_HOST = "192.168.0.1"
DEFAULT_USER = "tmadmin"
REMOTE_IMAGE = "/tmp/img.tar"
MARK = "__NIJIKA_RC_"          # command-result sentinel
SHELL_PROBE = "__NIJIKA_SHELL_OK__"


def info(msg):
    print("[ssh-flash] " + msg, file=sys.stderr)


def die(msg, code=1):
    print("[ssh-flash] error: " + msg, file=sys.stderr)
    sys.exit(code)


# --- MAC address and the default password ------------------------------------

def read_arp_mac(host):
    """Return the MAC address of host from the local ARP table, or None."""
    # Populate the ARP table with one reachability probe first.
    ping = ["ping", "-n", "-c", "1", "-W", "1", host]
    if sys.platform.startswith("win"):
        ping = ["ping", "-n", "1", "-w", "1000", host]
    try:
        subprocess.run(ping, stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, timeout=5)
    except Exception:
        pass

    mac_re = re.compile(r"([0-9a-fA-F]{2}(?:[:-][0-9a-fA-F]{2}){5})")
    host_token = re.compile(r"(^|[ (])" + re.escape(host) + r"([ )]|$)")

    for cmd in (["arp", "-a"], ["ip", "neigh", "show", host]):
        try:
            out = subprocess.run(cmd, capture_output=True, text=True,
                                 timeout=5).stdout
        except Exception:
            continue
        for line in out.splitlines():
            if host_token.search(line) or ("neigh" in cmd and host in line):
                m = mac_re.search(line)
                if m:
                    return m.group(1)
    return None


def default_password(host):
    """Build the stock default password Adm@XXXX from the router's MAC."""
    mac = read_arp_mac(host)
    if not mac:
        die("could not read the router's MAC address from the ARP table.\n"
            "  Reach the router first (open http://%s/), or pass --password."
            % host)
    hexed = re.sub(r"[^0-9a-fA-F]", "", mac).upper()
    last4 = hexed[-4:]
    info("router MAC %s -> default password Adm@%s" % (mac, last4))
    return "Adm@" + last4


# --- a minimal interactive shell over the SSH channel ------------------------

class StockShell:
    """Drive the stock D-Link CLI: enter the shell and run commands."""

    def __init__(self, client, timeout=30):
        self.timeout = timeout
        self.chan = client.invoke_shell(width=200, height=50)
        self.chan.settimeout(1.0)
        self.buf = ""
        time.sleep(1.0)
        self._drain(2.0)

    def _drain(self, seconds):
        end = time.time() + seconds
        while time.time() < end:
            try:
                data = self.chan.recv(65536)
                if not data:
                    break
                self.buf += data.decode("latin1")
            except socket.timeout:
                pass

    def _read_until(self, pattern, timeout):
        rx = re.compile(pattern)
        end = time.time() + timeout
        while time.time() < end:
            m = rx.search(self.buf)
            if m:
                return m
            try:
                data = self.chan.recv(65536)
                if data:
                    self.buf += data.decode("latin1")
            except socket.timeout:
                pass
        return None

    def enter_shell(self):
        """Leave the D-Link CLI prompt for a shell. Return True on success."""
        self.buf = ""
        self.chan.send("sh\n")
        time.sleep(0.5)
        self.chan.send("echo " + SHELL_PROBE + "\n")
        m = self._read_until(r"\n" + SHELL_PROBE + r"\s*\r?\n", 10)
        return m is not None

    def run(self, cmd, timeout=None):
        """Run cmd in the shell. Return (output, exit_code)."""
        timeout = timeout or self.timeout
        tag = MARK + str(int(time.time() * 1000) % 1000000) + "_"
        self.buf = ""
        # The real result line carries the expanded status; the echoed
        # command line carries the literal "$?", so the digit match is
        # unambiguous.
        self.chan.send("%s; echo %s$?_\n" % (cmd, tag))
        m = self._read_until(tag + r"(\d+)_", timeout)
        if m is None:
            raise RuntimeError("timeout waiting for: %s" % cmd)
        rc = int(m.group(1))
        out = self.buf[:m.start()]
        # Drop the echoed command line (first line of the captured text).
        lines = out.splitlines()
        if lines and cmd[:20] in lines[0]:
            lines = lines[1:]
        return "\n".join(lines).strip(), rc

    def send_raw(self, text):
        self.chan.send(text)


# --- serve the image over HTTP for the router to fetch -----------------------

def lan_ip_towards(host):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect((host, 9))
        return s.getsockname()[0]
    finally:
        s.close()


class _QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a):
        pass


def serve_file(path, bind_ip):
    directory = os.path.dirname(os.path.abspath(path))

    def handler(*args, **kw):
        return _QuietHandler(*args, directory=directory, **kw)

    httpd = http.server.ThreadingHTTPServer((bind_ip, 0), handler)
    port = httpd.server_address[1]
    t = threading.Thread(target=httpd.serve_forever, daemon=True)
    t.start()
    return httpd, port


# --- main --------------------------------------------------------------------

def md5_file(path):
    h = hashlib.md5()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def connect(host, port, user, password):
    import paramiko
    client = paramiko.SSHClient()
    client.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    client.connect(host, port=port, username=user, password=password,
                   look_for_keys=False, allow_agent=False, timeout=15,
                   banner_timeout=30, auth_timeout=30)
    return client


def main():
    ap = argparse.ArgumentParser(
        description="Install a DPN-FX3060V factory image over SSH from the "
                    "stock shell (bypasses the web GUI signature check).")
    ap.add_argument("--image", required=True,
                    help="factory .bin to install (patched V2.0.6 or NijikaWrt)")
    ap.add_argument("--host", default=DEFAULT_HOST,
                    help="router address (default %s)" % DEFAULT_HOST)
    ap.add_argument("--port", type=int, default=22, help="SSH port (default 22)")
    ap.add_argument("--user", default=DEFAULT_USER,
                    help="login user (default %s)" % DEFAULT_USER)
    ap.add_argument("--password", default=None,
                    help="login password (default: derived from the MAC)")
    ap.add_argument("--bank", type=int, choices=(0, 1), default=None,
                    help="target bank (default: the inactive bank)")
    ap.add_argument("--yes", action="store_true",
                    help="do not ask before writing the firmware")
    args = ap.parse_args()

    if not os.path.isfile(args.image):
        die("image not found: %s" % args.image)
    try:
        import paramiko  # noqa: F401
    except ImportError:
        die("paramiko is required: pip install paramiko")

    info("Secure Shell (SSH) must be enabled on the router.")
    info("Stock GUI: Advance -> Remote Access -> Secure Shell(SSH), LAN, "
         "Apply Changes.")

    local_md5 = md5_file(args.image)
    info("image: %s (%d bytes, md5 %s)"
         % (args.image, os.path.getsize(args.image), local_md5))

    # --- authentication ------------------------------------------------------
    import paramiko
    if args.password is not None:
        password = args.password
        asked = True
    else:
        password = default_password(args.host)
        asked = False

    client = None
    while client is None:
        try:
            info("connecting to %s@%s" % (args.user, args.host))
            client = connect(args.host, args.port, args.user, password)
        except paramiko.AuthenticationException:
            if not asked:
                info("the \"%s\" login failed: the stock password has been "
                     "changed." % args.user)
            password = getpass.getpass(
                "password for %s@%s: " % (args.user, args.host))
            asked = True
        except Exception as e:
            die("connection failed: %s" % e)
    info("logged in")

    # --- enter the stock shell ----------------------------------------------
    shell = StockShell(client)
    if not shell.enter_shell():
        die("could not reach a shell from the D-Link CLI (sent \"sh\").")
    info("stock shell ready")

    # --- target bank ---------------------------------------------------------
    cmdline, _ = shell.run("cat /proc/cmdline")
    if "root=31:8" in cmdline:
        running = 0
    elif "root=31:11" in cmdline:
        running = 1
    else:
        running = None
    if args.bank is not None:
        bank = args.bank
    elif running is not None:
        bank = 1 - running
    else:
        die("could not read the running bank from /proc/cmdline; pass --bank.")
    if running is not None and bank == running:
        die("bank %d is the running bank; refusing to overwrite it." % bank)
    info("running bank: %s, target bank: %d"
         % ("?" if running is None else running, bank))

    if not args.yes:
        ans = input("[ssh-flash] write %s to bank %d and reboot? [y/N] "
                    % (os.path.basename(args.image), bank))
        if ans.strip().lower() not in ("y", "yes"):
            die("aborted by the user", code=0)

    # --- copy the image over HTTP -------------------------------------------
    bind_ip = lan_ip_towards(args.host)
    httpd, port = serve_file(args.image, bind_ip)
    url = "http://%s:%d/%s" % (bind_ip, port, os.path.basename(args.image))
    info("serving the image at %s" % url)
    try:
        shell.run("rm -f " + REMOTE_IMAGE)
        out, rc = shell.run("curl -s -o %s '%s' && echo done"
                            % (REMOTE_IMAGE, url), timeout=600)
        if rc != 0 or "done" not in out:
            die("the router could not fetch the image (curl rc=%d).\n"
                "  Check that the router reaches %s (PC firewall).\n%s"
                % (rc, bind_ip, out))
    finally:
        httpd.shutdown()

    remote_md5, _ = shell.run("md5sum %s" % REMOTE_IMAGE)
    remote_md5 = remote_md5.split()[0] if remote_md5 else ""
    if remote_md5 != local_md5:
        die("md5 mismatch after copy (local %s, router %s)"
            % (local_md5, remote_md5))
    info("image copied and verified on the router (md5 %s)" % remote_md5)

    # --- run the stock installer --------------------------------------------
    info("running fwu.sh for bank %d" % bank)
    out, rc = shell.run(
        "cd /tmp && tar xf %s fwu.sh && sh fwu.sh %d %s"
        % (REMOTE_IMAGE, bank, REMOTE_IMAGE), timeout=600)
    print(out)
    if rc != 0 or "Successfully updated image %d" % bank not in out:
        die("the installer did not finish (rc=%d). Nothing was committed.\n"
            "  The running firmware is untouched; see the output above." % rc)
    info("bank %d written" % bank)

    # --- trial boot and commit ----------------------------------------------
    # U-Boot boots the new bank once with its watchdog; the stock fw_loaded.sh
    # commits it on a good boot because sw_updater is not empty (not OMCI).
    info("setting the trial boot for bank %d" % bank)
    shell.run("nv setenv sw_tryactive %d" % bank)
    shell.run("nv setenv sw_updater ssh")
    try_now, _ = shell.run("nv getenv sw_tryactive")
    info(try_now or "sw_tryactive set")

    info("rebooting into bank %d" % bank)
    shell.send_raw("reboot\n")
    time.sleep(2)
    client.close()
    info("done. The router reboots into bank %d. On a good boot it keeps the "
         "new firmware; otherwise it returns to bank %s."
         % (bank, "?" if running is None else running))


if __name__ == "__main__":
    main()
