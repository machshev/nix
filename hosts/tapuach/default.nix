{
  inputs,
  user-helpers,
  pkgs,
  lib,
  ...
}: {
  imports = [
    ./bluetooth-reset.nix
    ./fs.nix
  ];

  boot.kernelPackages = lib.mkForce pkgs.linuxPackages;

  machshev = {
    hostName = "tapuach";
    machineID = "586e11ccadb426b529218dc46831ebde";
    applyUdevRules = true;
    autoupdate.enable = true;
    closedFirmwareUpdates = true;
    graphics.enable = true;
    games = {
      enable = true;
      steam.enable = true;
      midtownMadness2.enable = true;
      qatanVoice.enable = true;
    };
    sdr = true;
  };

  # The Broadcom BCM20703 here (an Apple part) corrupts mSBC voice over USB
  # ("corrupted SCO packet"), so a headset in headset mode, with its mic on,
  # loses its audio. CVSD is narrower but works.
  services.pipewire.wireplumber.extraConfig."10-bluetooth"."monitor.bluez.properties"."bluez5.enable-msbc" = lib.mkForce false;

  # Joseph's soundcore Q20i is the default speaker and mic whenever it is
  # connected, so Mumble (on "Default") uses it. WirePlumber ranks a device
  # someone picked by hand at 30000 plus its priority, so 40000 beats that too;
  # once the headset disconnects, the remembered choice applies again. The mic
  # is the loopback source WirePlumber keeps for the headset: an app recording
  # from it switches the headset into headset mode.
  services.pipewire.wireplumber.extraConfig."11-soundcore-default"."monitor.bluez.rules" = [
    {
      matches = [
        {"node.name" = "bluez_input.84:9D:4B:AF:3E:67";}
        {
          "api.bluez5.address" = "84:9D:4B:AF:3E:67";
          "media.class" = "Audio/Sink";
        }
      ];
      actions.update-props."priority.session" = 40000;
    }
  ];

  users.users.david = user-helpers.mkUserCfg {
    inherit pkgs;
    name = "david";
  };

  users.users.josephm = user-helpers.mkUserCfg {
    inherit pkgs;
    name = "josephm";
  };

  home-manager = user-helpers.mkHomeManager {
    inherit inputs;
    users = ["david" "josephm"];
    isDesktop = true;
  };

  # Keep the workstation available over SSH while GDM is at the login screen.
  services.displayManager.gdm.autoSuspend = false;

  # Workstation set default root password - MUST be changed on first login
  users.users.root.initialHashedPassword = "$6$z8fXf0P0ap18L20y$NCe1iQXlG.Rv.br/sAnj7cpIQk5pvpikddLfxQKebJU0xJhsGj9/Pyu.MQ2vW/9St7unvHQo5AoqsjUX8bqZl1";

  system.stateVersion = "25.05";
}
