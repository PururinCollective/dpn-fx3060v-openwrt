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

Secure Shell (SSH) must be enabled on the router. On the stock GUI:
Advance -> Remote Access -> Secure Shell(SSH), tick the LAN box for IPv4 and
IPv6 and Apply Changes. When SSH does not answer, this tool enables it through
the stock web GUI by itself (the web GUI and SSH share the user name and
password): it posts the Remote Access form with the SSH LAN boxes ticked, then
retries the SSH login. Pass --no-web-enable to skip that step.

Auto login: the default account is "tmadmin" with the password "Adm@XXXX",
where XXXX is the last four hexadecimal digits of the router's MAC address in
upper case. The tool reads the MAC from the local ARP table (arp -a) for the
router's IP address. For the example

    anime4000@pururin-re:~$ arp -a
    ? (192.168.0.1) at 40:86:cb:76:7e:45 [ether] on enp4s0

the last four digits are 7E45, so the password is "Adm@7E45". When the
"tmadmin" login fails, the stock password has been changed: the tool reports
this and asks for the password.

Requirements: python3 and paramiko 3.x (pip install 'paramiko<4'). paramiko 4
and later removed the ssh-rsa host key the stock dropbear presents, so they
cannot connect to it. The web GUI step uses the Python standard library only.
The router needs "curl", which the stock firmware has; the tool serves the
image over HTTP on the LAN for the router to fetch.

Usage:
    tools/ssh-flash.py --image DPN-FX3060V_V2.0.6_unlocked.bin
    tools/ssh-flash.py --image <image> --host 192.168.0.1 --user tmadmin
"""

import argparse
import getpass
import hashlib
import http.cookiejar
import http.server
import os
import re
import socket
import ssl
import string
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from html.parser import HTMLParser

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

    def __init__(self, transport, timeout=30):
        self.timeout = timeout
        self.chan = transport.open_session()
        self.chan.get_pty(width=200, height=50)
        self.chan.invoke_shell()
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
    """Open and authenticate an SSH transport to the stock dropbear.

    The stock dropbear offers only legacy algorithms (an ssh-rsa/SHA-1 host
    key, SHA-1 key exchange, CBC ciphers). Modern paramiko disables those by
    default and the negotiation fails with "no acceptable host key", so the
    legacy algorithms are added back to paramiko's sets here.
    """
    import paramiko
    sock = socket.create_connection((host, port), timeout=15)
    transport = paramiko.Transport(sock)
    opts = transport.get_security_options()

    def add(attr, extra):
        current = list(getattr(opts, attr))
        for algo in extra:
            if algo in current:
                continue
            trial = current + [algo]
            try:
                setattr(opts, attr, tuple(trial))
                current = trial
            except ValueError:
                pass            # this paramiko build does not know it

    add("key_types", ("rsa-sha2-512", "rsa-sha2-256", "ssh-rsa", "ssh-dss"))
    add("kex", ("diffie-hellman-group14-sha1", "diffie-hellman-group1-sha1",
                "diffie-hellman-group-exchange-sha1"))
    add("ciphers", ("aes128-ctr", "aes256-ctr", "aes128-cbc", "aes256-cbc",
                    "3des-cbc"))
    add("digests", ("hmac-sha2-256", "hmac-sha1"))

    try:
        transport.start_client(timeout=30)
        transport.auth_password(user, password)
    except paramiko.AuthenticationException:
        transport.close()
        raise
    except Exception:
        transport.close()
        raise
    if not transport.is_authenticated():
        transport.close()
        raise paramiko.AuthenticationException("password authentication failed")
    return transport


# --- enable SSH through the stock web GUI (boa) ------------------------------
# When SSH does not answer, the service is off in the stock web GUI
# (Advance -> Remote Access -> Secure Shell(SSH)). The web GUI uses the same
# user name and password as SSH. This posts the Remote Access form (boa
# formSAC) with the SSH LAN boxes ticked, for IPv4 and IPv6, then the caller
# retries the SSH login. The form is read live, so the checkbox field names
# are taken from the page the router serves, not hardcoded.

# The Remote Access page candidates (the form's "submit-url" is /rmtacc.asp).
RMTACC_PAGES = ("/rmtacc.asp", "/admin/rmtacc.asp")

# encodeURIComponent keeps A-Za-z0-9 and -_.!~*'() ; the page's postTableEncrypt
# then escapes ! ' ( ) ~ and turns a space into "+". The net unescaped set:
_JS_SAFE = frozenset(string.ascii_letters + string.digits + "-_.*")


def js_urlencode(value):
    """URL-encode as the stock web GUI's postTableEncrypt does."""
    out = []
    for b in str(value).encode("utf-8"):
        ch = chr(b)
        if ch in _JS_SAFE:
            out.append(ch)
        elif ch == " ":
            out.append("+")
        else:
            out.append("%%%02X" % b)
    return "".join(out)


def boa_postsecurity_csum(prefix):
    """The postSecurityFlag checksum boa computes over the posted form.

    A 16-bit one's-complement sum over the body as 32-bit big-endian words,
    the same arithmetic as postTableEncrypt (common_sub.js) and boa
    (asp_page.c). "prefix" is the posted body up to the postSecurityFlag
    field, which is what boa checksums.
    """
    data = prefix.encode("latin1")
    n = len(data)
    csum = 0
    i = 0
    while i < n:
        if i + 4 > n:
            if i < n:
                csum += data[i] << 24
            if i + 1 < n:
                csum += data[i + 1] << 16
            if i + 2 < n:
                csum += data[i + 2] << 8
            break
        csum += ((data[i] << 24) + (data[i + 1] << 16)
                 + (data[i + 2] << 8) + data[i + 3])
        i += 4
    csum &= 0xffffffff
    csum = (csum & 0xffff) + (csum >> 16)
    csum &= 0xffff
    return (~csum) & 0xffff


class _FormCollector(HTMLParser):
    """Collect the controls of every <form> on a boa page, in document order."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.forms = []
        self._form = None
        self._select = None

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == "form":
            self._form = {"action": a.get("action", ""),
                          "method": (a.get("method") or "get").lower(),
                          "controls": []}
            self.forms.append(self._form)
        elif self._form is None:
            return
        elif tag == "input":
            self._form["controls"].append({
                "kind": "input",
                "type": (a.get("type") or "text").lower(),
                "name": a.get("name"),
                "value": a.get("value", ""),
                "checked": "checked" in a,
                "disabled": "disabled" in a,
            })
        elif tag == "textarea":
            self._form["controls"].append({
                "kind": "input", "type": "text", "name": a.get("name"),
                "value": a.get("value", ""), "checked": False,
                "disabled": "disabled" in a})
        elif tag == "select":
            self._select = {"kind": "select", "name": a.get("name"),
                            "disabled": "disabled" in a, "value": None,
                            "first": None}
            self._form["controls"].append(self._select)
        elif tag == "option" and self._select is not None:
            val = a.get("value", "")
            if self._select["first"] is None:
                self._select["first"] = val
            if "selected" in a:
                self._select["value"] = val

    def handle_endtag(self, tag):
        if tag == "select":
            self._select = None
        elif tag == "form":
            self._form = None


def _pick_sac_form(forms):
    """Return the form that carries the SSH checkboxes, or None."""
    def has_ssh(form):
        return any(c.get("name") and "ssh" in c["name"].lower()
                   and c["kind"] == "input" and c["type"] == "checkbox"
                   for c in form["controls"])
    for form in forms:
        if "formsac" in form["action"].lower() and has_ssh(form):
            return form
    for form in forms:
        if has_ssh(form):
            return form
    return None


def build_sac_post(form, enable_names):
    """Serialise the Remote Access form with enable_names ticked.

    Mirrors the browser: disabled controls and unchecked boxes are left out,
    text and hidden fields keep their served value, the Apply button ("set")
    is included. The postSecurityFlag checksum is computed over the result.
    """
    fields = []
    for c in form["controls"]:
        name = c.get("name")
        if not name or c.get("disabled") or name == "postSecurityFlag":
            continue
        if c["kind"] == "select":
            val = c["value"] if c["value"] is not None else (c["first"] or "")
            fields.append((name, val))
            continue
        t = c["type"]
        if t in ("checkbox", "radio"):
            if c["checked"] or name in enable_names:
                fields.append((name, c["value"] or "1"))
        elif t == "submit":
            if name:            # the clicked Apply button (name "set")
                fields.append((name, c["value"]))
        elif t in ("button", "reset", "image", "file"):
            continue
        else:                   # text, hidden, password, number, ...
            fields.append((name, c["value"]))
    prefix = "".join("%s=%s&" % (js_urlencode(n), js_urlencode(v))
                     for n, v in fields)
    csum = boa_postsecurity_csum(prefix)
    return prefix + "postSecurityFlag=" + str(csum)


def _web_opener(user, password, bases):
    pwmgr = urllib.request.HTTPPasswordMgrWithDefaultRealm()
    for base in bases:
        pwmgr.add_password(None, base + "/", user, password)
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    return urllib.request.build_opener(
        urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()),
        urllib.request.HTTPBasicAuthHandler(pwmgr),
        urllib.request.HTTPDigestAuthHandler(pwmgr),
        urllib.request.HTTPSHandler(context=ctx))


def web_enable_ssh(host, user, password, want_wan=False, timeout=20):
    """Enable SSH on the stock web GUI Remote Access page.

    Returns "ok", "auth" (the GUI rejected the credentials), "nopage" (no
    Remote Access form found) or "error: <detail>".
    """
    bases = ["http://%s" % host, "https://%s" % host]
    opener = _web_opener(user, password, bases)
    hdrs = {"User-Agent": "nijika-ssh-flash"}

    page_url = form = None
    for base in bases:
        for pg in RMTACC_PAGES:
            url = base + pg
            try:
                resp = opener.open(urllib.request.Request(url, headers=hdrs),
                                   timeout=timeout)
                data = resp.read().decode("latin1", "replace")
            except urllib.error.HTTPError as e:
                if e.code in (401, 403):
                    return "auth"
                continue
            except Exception:
                continue
            collector = _FormCollector()
            collector.feed(data)
            form = _pick_sac_form(collector.forms)
            if form:
                page_url = url
                break
        if form:
            break
    if not form:
        return "nopage"

    ssh_boxes = [c["name"] for c in form["controls"]
                 if c["kind"] == "input" and c["type"] == "checkbox"
                 and c.get("name") and "ssh" in c["name"].lower()]
    enable = {n for n in ssh_boxes if n.lower().startswith("l")}  # LAN v4+v6
    if want_wan:
        enable |= {n for n in ssh_boxes if n.lower().startswith("w")}
    if not enable:
        return "error: no SSH checkbox on %s" % page_url
    info("web GUI: ticking %s on %s"
         % (", ".join(sorted(enable)), page_url))

    action = urllib.parse.urljoin(page_url, form["action"])
    body = build_sac_post(form, enable).encode("latin1")
    req = urllib.request.Request(
        action, data=body, headers={
            "Content-Type": "application/x-www-form-urlencoded",
            "Referer": page_url, "User-Agent": "nijika-ssh-flash"})
    try:
        opener.open(req, timeout=timeout).read()
    except urllib.error.HTTPError as e:
        if e.code in (401, 403):
            return "auth"
        return "error: HTTP %d from %s" % (e.code, action)
    except Exception as e:
        return "error: %s" % e
    return "ok"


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
    ap.add_argument("--no-web-enable", action="store_true",
                    help="do not enable SSH through the web GUI when it is off")
    ap.add_argument("--ssh-wan", action="store_true",
                    help="when enabling SSH through the web GUI, also open it "
                         "on the WAN (LAN only by default)")
    ap.add_argument("--yes", action="store_true",
                    help="do not ask before writing the firmware")
    args = ap.parse_args()

    if not os.path.isfile(args.image):
        die("image not found: %s" % args.image)
    try:
        import paramiko
    except ImportError:
        die("paramiko is required: pip install 'paramiko<4'")
    # The stock dropbear presents an ssh-rsa (SHA-1) host key. paramiko 4 and
    # later removed ssh-rsa, so they cannot negotiate with it at all ("no
    # acceptable host key"). paramiko 3.x still supports it.
    if "ssh-rsa" not in getattr(paramiko.Transport, "_key_info", {}):
        die("this paramiko (%s) dropped the ssh-rsa host key the stock\n"
            "  firmware uses. Install paramiko 3.x: pip install 'paramiko<4'"
            % getattr(paramiko, "__version__", "unknown"))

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

    # Connection-level failures (SSH is off / unreachable) trigger the web GUI
    # enable. A protocol/handshake failure means SSH is answering but could not
    # be negotiated: the web GUI would not help, so it is reported instead.
    conn_errors = (paramiko.ssh_exception.NoValidConnectionsError,
                   socket.timeout, TimeoutError, ConnectionError, OSError)
    client = None
    web_enabled = False     # SSH was turned on through the web GUI
    retries_left = 0        # reconnect attempts left after enabling SSH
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
        except conn_errors as e:
            # SSH did not answer: the service is probably off. Enable it
            # through the stock web GUI (same credentials), then retry.
            if web_enabled:
                if retries_left > 0:
                    retries_left -= 1
                    time.sleep(3)
                    continue
                die("SSH still does not answer on %s:%d after the web GUI "
                    "enabled it (%s)." % (args.host, args.port, e))
            if args.no_web_enable:
                die("could not reach SSH on %s:%d (%s).\n"
                    "  Enable it on the stock GUI: Advance -> Remote Access "
                    "-> Secure Shell(SSH),\n"
                    "  tick the LAN box for IPv4 and IPv6, Apply Changes; "
                    "then run this tool again." % (args.host, args.port, e))
            info("SSH did not answer on %s:%d; enabling it through the stock "
                 "web GUI." % (args.host, args.port))
            result = web_enable_ssh(args.host, args.user, password,
                                    want_wan=args.ssh_wan)
            if result == "auth":
                if not asked:
                    info("the web GUI rejected \"%s\": the stock password has "
                         "been changed." % args.user)
                password = getpass.getpass(
                    "password for %s@%s: " % (args.user, args.host))
                asked = True
                continue    # retry the web GUI with the new password
            if result != "ok":
                die("could not enable SSH through the web GUI (%s).\n"
                    "  Enable it by hand: Advance -> Remote Access -> Secure "
                    "Shell(SSH),\n"
                    "  tick the LAN box for IPv4 and IPv6, Apply Changes."
                    % result)
            web_enabled = True
            retries_left = 4
            info("SSH enabled through the web GUI; waiting for the service.")
            time.sleep(4)
        except paramiko.SSHException as e:
            die("SSH is answering on %s:%d but the handshake failed: %s\n"
                "  The stock dropbear uses legacy algorithms, which this tool "
                "already enables;\n  this is most likely a paramiko version "
                "mismatch." % (args.host, args.port, e))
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
    # The stock fwu.sh checks each image against md5.txt, which it reads from
    # its working directory with "grep ... md5.txt"; it extracts the large
    # members (dtb, kimage, rootfs) itself from the image path. Extract fwu.sh
    # and md5.txt into the working directory first. md5.txt is optional: an
    # image that does not ship one (the NijikaWrt factory image) still runs.
    info("running fwu.sh for bank %d" % bank)
    out, rc = shell.run(
        "cd /tmp && tar xf %s fwu.sh && { tar xf %s md5.txt 2>/dev/null || "
        "true; } && sh fwu.sh %d %s"
        % (REMOTE_IMAGE, REMOTE_IMAGE, bank, REMOTE_IMAGE), timeout=600)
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
