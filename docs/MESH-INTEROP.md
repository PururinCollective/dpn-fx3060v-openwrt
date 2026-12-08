# EasyMesh Interoperability

This page describes how NijikaWrt works in a Wi-Fi EasyMesh network with
devices of other vendors: a NijikaWrt controller with other EasyMesh agents,
and a NijikaWrt agent (mesh node) of another EasyMesh controller. The setup
of a NijikaWrt-only mesh is in [MESH.md](MESH.md).

Wi-Fi EasyMesh is a Wi-Fi Alliance standard for multi-AP networks. One
controller manages the agents over IEEE 1905.1 (EtherType `0x893A`), on the
LAN cable or on the WiFi backhaul. Devices of different vendors that follow
the standard can join one mesh; MikroTik advises testing a controller and
agent pair before use.

Status: no other-vendor combination is tested by the NijikaWrt maintainers.
The table below lists what is expected from the standard and what is
reported. Report a result (devices, firmware versions, role of each, wired
or WiFi backhaul, works or not) as an issue at this repository.

## The NijikaWrt side

NijikaWrt runs the stock Realtek EasyMesh stack of the D-Link firmware
(`/rtk/bin/map_controller`, `map_agent`, `map_checker`). Observed on the A1
test unit (stock V1.1.2 programs):

| Item | Value |
|---|---|
| Roles | controller, agent (Quick Setup > Device Role, Network > Wireless > EasyMesh) |
| Control protocol | IEEE 1905.1, Multi-AP Profile TLV (the programs contain the profile names R2 and R3; the profile they report is not yet checked) |
| Onboarding | WPS push button: Start pairing on the controller, the WPS button on the agent. DPP (Wi-Fi Easy Connect) is not offered |
| Mesh SSID security | WPA2-PSK + WPA3-SAE, AES (`authentication_type 96`, `encryption_type 8` in `/rtk/var/multiap.conf`), the NijikaWrt default |
| Backhaul SSID | `EasyMeshBH-...` on the backhaul radio (5 GHz by default), created by the stock stack |
| Wired backhaul | a LAN port; the controller and the agents in one Layer 2 network |
| Traffic separation (VLAN, R2) | off (`MAP_ENABLE_VLAN 0`); NijikaWrt does not set it |
| Devices per mesh | 6 (`max_num_device_allowed` of the stock controller) |
| What the controller sets on an agent | SSIDs, security, channel and channel width |

## Compatibility

| Controller | Agent | Status |
|---|---|---|
| NijikaWrt | NijikaWrt | not tested (see [MESH.md](MESH.md)) |
| other EasyMesh controller | NijikaWrt | reported in use (the channel of the NijikaWrt agent followed the controller); controller model not recorded |
| NijikaWrt | other EasyMesh agent | expected from the standard, not tested |
| stock D-Link / TM firmware (DPN-FX3060V) | NijikaWrt | expected (same Realtek stack), not tested |
| NijikaWrt | stock D-Link / TM firmware (DPN-FX3060V) | expected (same Realtek stack), not tested |
| MikroTik RouterOS | NijikaWrt | expected, not tested (MikroTik EasyMesh: see below) |
| NijikaWrt | MikroTik RouterOS | expected, not tested |

Mesh systems with their own protocol only (for example ASUS AiMesh, eero,
Google Nest Wifi) are not EasyMesh and do not join.
A device is EasyMesh when its vendor states EasyMesh support or it is listed
as Wi-Fi CERTIFIED EasyMesh by the Wi-Fi Alliance.

## Rules for a mixed mesh

* One controller per mesh. All other units are agents.
* Security of the main SSIDs: WPA2-PSK or WPA2-PSK + WPA3-SAE. WPS
  onboarding does not work with WPA3-SAE only on many devices (MikroTik
  documents it), and the agents take the security of the controller.
* The controller sets the SSIDs, the security and the channels of the
  agents. Change them on the controller only.
* Wired backhaul: the controller and the agents in one Layer 2 network
  (LAN ports, a switch between them is possible). No VLAN, firewall or
  filter between them that drops EtherType `0x893A` or multicast.
* Only the controller serves DHCP. A NijikaWrt agent turns its DHCP server
  off itself; on an agent of another vendor, turn the DHCP server off (or
  make the unit an access point or bridge) as its manual describes.
* Traffic separation (VLAN): leave it off on the other device, as NijikaWrt
  does.

## NijikaWrt controller, other agent

1. NijikaWrt: Network > Wireless > EasyMesh, Role **Controller**, Backhaul
   **5 GHz**, Apply EasyMesh. Set SSIDs, security and channels.
2. Other device: set it to EasyMesh agent (its manual: "agent",
   "satellite", "extender" or "mesh node" with EasyMesh), DHCP server off.
3. Wired: connect it to a LAN port of NijikaWrt. WiFi: NijikaWrt
   Network > Wireless > EasyMesh, **Start pairing**, then the WPS / pairing
   button of the agent within two minutes.
4. Check: the agent is in the DHCP lease list of NijikaWrt (Network > LAN,
   DHCP lease) and sends the SSIDs of NijikaWrt.

## NijikaWrt agent, other controller

1. NijikaWrt, connected only to the PC: Quick Setup > Device Role,
   **Mesh Node (EasyMesh agent)**, Backhaul **5 GHz**, Save & Apply.
2. Other device: EasyMesh controller on (its manual: "EasyMesh",
   "controller", "main router").
3. Wired: connect a LAN port of NijikaWrt to a LAN port of the controller.
   WiFi: start pairing (WPS) on the controller, then press the WPS button of
   the NijikaWrt unit within two minutes.
4. Check on NijikaWrt (at the address the controller gives it): Network >
   Wireless > EasyMesh, Status `agent; running: map_agent ...`, and the
   SSIDs and channel of the controller on the radio tabs.

## MikroTik RouterOS

MikroTik added EasyMesh to RouterOS 7 (first in the 7.26 beta; check the
MikroTik changelog for the release that has it). From the MikroTik manual
("Configuring EasyMesh"):

* Configured on the command line only, no WinBox / WebFig page yet.
* Works only with the `wifi-qcom` and `wifi-qcom-ac` driver packages.
* Roles: `controller`, `agent`, `controller-and-agent` (main router).
* Onboarding: WPS push button (controller first, then agent), or a LAN
  cable (no WPS). DPP is not implemented (`dpp-onboarding=no`).
* WPS onboarding needs the fronthaul security `wpa2-psk` or
  `wpa2-psk,wpa3-psk`; not WPA3 (SAE) only.
* Wired backhaul: the Ethernet port of the agent in its bridge, controller
  and agents in one Layer 2 network.
* A radio runs one manager: EasyMesh and CAPsMAN do not share a radio.

The commands below follow that manual. Interface and bridge names are
examples; check the manual of the RouterOS version in use.

### MikroTik controller, NijikaWrt agent

On the MikroTik router (`controller-and-agent`):

```
/interface/wifi/configuration
add name=fhaul ssid=Home security.authentication-types=wpa2-psk,wpa3-psk security.passphrase=<password>
add name=bhaul ssid=HomeBH security.authentication-types=wpa2-psk security.passphrase=<password>
/interface/wifi
set [find] configuration.manager=easymesh
/interface/wifi/easymesh
set enabled=yes role=controller-and-agent bridge=bridge bhaul-configuration=bhaul fhaul-configurations=fhaul dpp-onboarding=no
```

On NijikaWrt: Quick Setup > Device Role, **Mesh Node**, Save & Apply.

Backhaul: a cable from a LAN port of NijikaWrt to a bridge port of the
MikroTik router, or WiFi pairing: on MikroTik
`/interface/wifi/easymesh/wps-push-button`, then the WPS button of the
NijikaWrt unit within two minutes.

Check on MikroTik:

```
/interface/wifi/easymesh/topology/print
/interface/wifi/easymesh/bss/print
```

### NijikaWrt controller, MikroTik agent

On NijikaWrt: Network > Wireless > EasyMesh, Role **Controller**, Apply
EasyMesh. Keep the main SSIDs at WPA2-PSK or WPA2-PSK + WPA3-SAE.

On the MikroTik device (DHCP server off, its LAN in the bridge):

```
/interface/wifi
set [find] configuration.manager=easymesh
/interface/wifi/easymesh
set enabled=yes role=agent bridge=bridge dpp-onboarding=no
```

Do not set `bhaul-configuration` or `fhaul-configurations` on the agent: the
controller sends them.

Backhaul: a cable from a bridge port of the MikroTik device to a LAN port of
NijikaWrt, or WiFi pairing: NijikaWrt **Start pairing**, then on MikroTik
`/interface/wifi/easymesh/wps-push-button` within two minutes.

Check on MikroTik: `/interface/wifi/easymesh/print`, field `agent-state`
(`wired-backhaul-connected` or `wifi-backhaul-connected`).

## References

* Wi-Fi Alliance, Wi-Fi EasyMesh:
  <https://www.wi-fi.org/discover-wi-fi/wi-fi-easymesh>
* MikroTik manual, Configuring EasyMesh:
  <https://manual.mikrotik.com/docs/wireless/wifi/configuring-easymesh/>
* MikroTik manual, WiFi: <https://manual.mikrotik.com/docs/wireless/wifi/>
