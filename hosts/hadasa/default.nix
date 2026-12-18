{
  inputs,
  user-helpers,
  pkgs,
  lib,
  ...
}: {
  imports = [
    ./fs.nix
  ];

  boot.kernelPackages = lib.mkForce pkgs.linuxPackages;

  machshev = {
    hostName = "hadasa";
    machineID = "efbd05b7865e4152b98207339f6a2cec";
    applyUdevRules = true;
    autoupdate.enable = false;
    nixAutoGC = false;
    closedFirmwareUpdates = true;
    graphics.enable = true;
    vulkan = false;
    games = {
      enable = true;
      midtownMadness2.enable = true;
      qatanVoice.enable = true;
    };
  };

  # Any Bluetooth headset or speaker is the default speaker and mic whenever it
  # is connected, so Mumble (on "Default") uses it. WirePlumber ranks a device
  # someone picked by hand at 30000 plus its priority, so 40000 beats that too;
  # once it disconnects, the remembered choice applies again. The mic is the
  # loopback source WirePlumber keeps for each headset (named with the address's
  # colons, unlike the headset's own nodes): an app recording from it switches
  # the headset into headset mode.
  services.pipewire.wireplumber.extraConfig."11-bluetooth-default"."monitor.bluez.rules" = [
    {
      matches = [
        {"node.name" = "~^bluez_input\\.[0-9A-F:]+$";}
        {"node.name" = "~^bluez_output\\.";}
      ];
      actions.update-props."priority.session" = 40000;
    }
  ];

  users.users.david = user-helpers.mkUserCfg {
    inherit pkgs;
    name = "david";
  };

  users.users.lydiam = user-helpers.mkUserCfg {
    inherit pkgs;
    name = "lydiam";
  };

  home-manager = user-helpers.mkHomeManager {
    inherit inputs;
    users = ["david" "lydiam"];
    isDesktop = true;
  };

  # Keep the workstation available over SSH while GDM is at the login screen.
  services.displayManager.gdm.autoSuspend = false;

  # Workstation set default root password - MUST be changed on first login
  users.users.root.initialHashedPassword = "$6$z8fXf0P0ap18L20y$NCe1iQXlG.Rv.br/sAnj7cpIQk5pvpikddLfxQKebJU0xJhsGj9/Pyu.MQ2vW/9St7unvHQo5AoqsjUX8bqZl1";

  system.stateVersion = "25.05";
}
