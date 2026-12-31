# Lock sway when idle and always before sleep.
#
# This is the "manual" inactivity lock-out declared by lowrisc.inactivity_lock
# in hosts/avodah, so don't drop it without changing that too.
{pkgs, ...}: let
  lock = "${pkgs.swaylock}/bin/swaylock -f -c 000000";
  swaymsg = "${pkgs.sway}/bin/swaymsg";
in {
  services.swayidle = {
    enable = true;
    systemdTargets = ["sway-session.target"];
    timeouts = [
      {
        timeout = 300;
        command = lock;
      }
      {
        timeout = 600;
        command = ''${swaymsg} "output * power off"'';
        resumeCommand = ''${swaymsg} "output * power on"'';
      }
    ];
    events = {
      before-sleep = lock;
      # loginctl lock-session
      inherit lock;
    };
  };
}
