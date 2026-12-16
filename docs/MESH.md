# EasyMesh Configuration (A1 and B1)

This page describes how to set up a Wi-Fi EasyMesh network with NijikaWrt
units: one router (the EasyMesh controller) and one or more mesh nodes (the
EasyMesh agents, also called satellites). The mesh is run by the stock
Realtek EasyMesh stack inside `/rtk` (`map_controller`, `map_agent`,
`map_checker`); NijikaWrt sets its role and keeps it at every boot
(`nijika.vendor.easymesh`).

Status: the controller role runs on the A1 test unit. A NijikaWrt mesh node
of a NijikaWrt controller is not yet tested on hardware, on the A1 or on the
B1. The B1 has the same WiFi chips as the A1 (RTL8852CE 5 GHz, RTL8192XB
2.4 GHz) and the same stock EasyMesh programs are expected; until it is
tested, treat the B1 steps as untested. Report results with the
`nijika boot` output and the log of both units.

## Roles

| Device role (Quick Setup) | EasyMesh role | `MAP_CONTROLLER` | LAN | WiFi settings |
|---|---|---|---|---|
| Router | controller | 1 | DHCP server (`DHCP_MODE 2`) | set on this unit |
| Mesh Node | agent | 2 | DHCP client of the controller LAN (`DHCP_MODE 3`) | set by the controller |

* The controller is the router that serves the LAN and connects to the
  Internet over PON. Only one controller per mesh.
* A mesh node needs no fibre. Its PON, Internet, WiFi and VoIP settings are
  not used: Quick Setup shows only the Device Role section on a mesh node.
* The controller sets the SSIDs, the security and the channel and channel
  width of every mesh node. The stock `map_agent` writes them to the
  configuration of the node when it joins (channel: `map_reinit -b`, then
  `sysconf multi_ap_set_band`). A value changed on the node is overwritten
  at the next join, so Network > Wireless shows them read-only on a mesh
  node. Mode, transmit power and the Advanced tab stay local to each unit.
* The stock D-Link/TM role "auto" is not used: with no fibre, the WPS button
  makes such a unit a mesh node. NijikaWrt keeps the role chosen here.

## Before you start

* Every unit runs NijikaWrt, and `nijika boot` shows `[ OK ]` on each
  (one bank keeps the stock firmware, AGENTS.md section 10).
* All units leave the factory with the LAN address `192.168.0.1`. Configure
  one unit at a time, with only that unit connected to the PC.
* On the future mesh node, note its LAN MAC address (`ip link show br0` on
  the node, or the label). After the role change the node gets its address
  from the controller, and the MAC address finds it in the lease list.

## Step 1: the controller

On the router that serves the LAN:

1. Network > Wireless > EasyMesh: Role **Controller**, Backhaul **5 GHz**,
   Apply EasyMesh. Controller is the NijikaWrt default.
2. Set the SSIDs and security on the 5 GHz and 2.4 GHz tabs. Band steering
   works only when both main SSIDs have the same name and password.
3. Set a fixed channel on each radio if the mesh is to use one. The mesh
   nodes follow the channel of the controller.

## Step 2: the mesh node

On the unit that becomes a mesh node, connected only to the PC:

1. Quick Setup > Device Role: **Mesh Node (EasyMesh agent)**.
2. Backhaul: **5 GHz** (the default) or 2.4 GHz. With a LAN cable to the
   controller, the wired backhaul is used instead.
3. Save & Apply, and confirm. The device reboots, the LAN becomes a DHCP
   client and the DHCP server of the node stops. LuCI is no longer reachable
   at `192.168.0.1` on this unit.

The same setting is on Network > Wireless > EasyMesh (Role **Agent (mesh
node)**, Apply EasyMesh).

Do this before the node is connected to the controller LAN: two DHCP servers
and two units with the address `192.168.0.1` on one LAN disturb the clients.

## Step 3: the backhaul

Wired backhaul (recommended):

1. Connect a LAN port of the mesh node to a LAN port of the controller (the
   same Layer 2 network; a switch between them is possible).
2. The stock `map_agent` finds the controller on the cable and does not use
   the WiFi backhaul.

WiFi backhaul:

1. Place the mesh node within range of the controller.
2. On the controller: Network > Wireless > EasyMesh, Start pairing.
3. Within two minutes, press the WPS button on the mesh node. The node
   connects to the backhaul SSID of the controller (`EasyMeshBH-...`).

Pairing from the web GUI of the mesh node is not available: the node pairs
with its WPS button.

## Step 4: check

On the controller:

* Network > LAN, DHCP lease: the mesh node is listed with its MAC address.
  Its address there is the LuCI address of the node.
* Network > Wireless > EasyMesh, Status: `controller; running:
  map_controller, map_checker`.

On the mesh node (at its new address):

* Network > Wireless > EasyMesh, Status: `agent; running: map_agent, ...`.
* Network > Wireless: the SSIDs and the channel are those of the controller.
* Network > LAN, DHCP server: Mode **DHCP client (mesh node)**.

From the command line of either unit:

```
ubus call nijika easymesh_get
logread -e rtk-vendor
```

## Back to a router

1. Disconnect the mesh node from the controller LAN.
2. Open LuCI of the node at the address the controller gave it, or connect
   the PC to the node and renew the PC address.
3. Quick Setup > Device Role: **Router**, Save & Apply. The device reboots
   and the LAN returns to
   the router address of the node (`192.168.0.1` unless changed) and its
   DHCP server starts. The node becomes an EasyMesh controller of its own.
4. Set the SSIDs and channels of the unit again: it keeps the ones the old
   controller wrote.

## Notes

* The channel of a mesh node follows the controller (reported as "the
  channel resets itself": a channel set on the node goes back to the
  channel of the controller after a restart). Change the channel on the
  controller.
* EasyMesh devices of other vendors, including MikroTik:
  [MESH-INTEROP.md](MESH-INTEROP.md).
* See [WIFI.md](WIFI.md) for the WiFi features of the stock stack and
  [BOA.md](BOA.md) for the stock configuration keys.
