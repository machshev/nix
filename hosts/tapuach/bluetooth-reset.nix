# The Apple Broadcom BCM20703 (USB 05ac:8294) sometimes fails its reset at
# boot ("hci0: command 0x0c03 tx timeout", "BCM: Reset failed (-110)"), and
# bluetoothd then has no controller. It has stayed stuck across reboots and
# power-offs, but re-authorising the USB device makes btusb probe it again.
{pkgs, ...}: let
  reset = pkgs.writeShellApplication {
    name = "bluetooth-usb-reset";
    runtimeInputs = [pkgs.bluez pkgs.coreutils pkgs.gnugrep];
    text = ''
      dev=""
      for d in /sys/bus/usb/devices/*; do
        if [ "$(cat "$d/idVendor" 2>/dev/null)" = 05ac ] &&
          [ "$(cat "$d/idProduct" 2>/dev/null)" = 8294 ]; then
          dev=$d
        fi
      done
      if [ -z "$dev" ]; then
        echo "Bluetooth USB device 05ac:8294 not found"
        exit 0
      fi

      # bluetoothd can take a few seconds to register a working controller.
      has_controller() {
        for _ in $(seq 15); do
          if timeout 5 bluetoothctl list | grep -q '^Controller'; then
            return 0
          fi
          sleep 1
        done
        return 1
      }

      for attempt in 1 2 3; do
        if has_controller; then
          echo "Bluetooth controller is up"
          exit 0
        fi
        echo "No Bluetooth controller; resetting $dev (attempt $attempt)"
        echo 0 > "$dev/authorized"
        sleep 2
        echo 1 > "$dev/authorized"
      done

      if has_controller; then
        echo "Bluetooth controller is up"
        exit 0
      fi
      echo "Bluetooth controller still missing after 3 resets"
      exit 1
    '';
  };
in {
  systemd.services.bluetooth-usb-reset = {
    description = "Reset the Bluetooth USB controller if it failed to start";
    wantedBy = ["multi-user.target"];
    wants = ["bluetooth.service"];
    after = ["bluetooth.service"];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${reset}/bin/bluetooth-usb-reset";
    };
  };
}
