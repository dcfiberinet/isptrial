# ISP Management Solution - Trial Version

A free trial of ISP Management Solution, the web dashboard for MikroTik PPPoE, HotSpot and User Manager.

## Install (Ubuntu 22.04 / 24.04 or Debian 12)

```bash
curl -fsSLO https://raw.githubusercontent.com/YOUR-GITHUB-NAME/YOUR-REPO/main/install-ispmstrial.sh
sudo bash install-ispmstrial.sh
```

The installer asks for the **package password** only. Everything else is set for you:

- The dashboard runs on port **8080**: open `http://<server-ip>:8080`
- It runs as the `ispmstrial` service and starts by itself after a reboot
- It installs `unrar` to open the password-protected package
- It **compiles the program on your server** (no readable source is left) and **locks it to that machine**, so the folder cannot be copied to another computer and run. This adds a few minutes to the install and needs internet for the build tools. To install the readable version instead (for testing only), run `sudo COMPILE=0 bash install-ispmstrial.sh`.

After the install, create the administrator account, then go to **Settings > Connection Setup** and enter your MikroTik's IP address and API login (API service on port 8728).

## What the trial includes

The trial is the **full package** of ISP Management Solution for **1 hour of use**. Every page and feature works, with a TRIAL watermark on every card. The hour counts only while the dashboard is running.

**When the hour is used up, the trial removes itself from the server**: the program, its service and its data (clients, payments and settings entered during the trial). Your MikroTik router is not changed. A warning shows in the dashboard during the last 10 minutes. Installing the trial again on the same server is refused.

The trial cannot be updated with the in-app Software Update.

Some modules show a preview only. **Geographical, Sales & Inventory, Technical JO, Staff Management, OLT Integration, ONU ACS and SNMP Connection** open as a screenshot of the page with a note that the feature is in the full package. The server refuses those modules' requests in the trial.

## Copy protection

- **Compiled on your server.** The program is built into machine code during the install, and the readable Python is removed, so no source is left on the server.
- **Locked to that machine.** On its first start it binds to the server (its `/etc/machine-id`). Copy the folder to another computer and it will not run there.
- A root user on the server can still dig in; this stops casual copying and running the trial on a second machine.

**Purchase the full package of ISP Management Solution to keep using it.**

## Service commands

```bash
sudo systemctl status ispmstrial      # is it running?
sudo systemctl restart ispmstrial     # restart it
sudo journalctl -u ispmstrial -n 50   # recent log
```
