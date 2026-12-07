{
  inputs,
  pkgs,
  user-helpers,
  ...
}: {
  imports = [
    ./fs.nix
  ];

  machshev = {
    hostName = "gadol";
    machineID = "127faeee905223190bb95dba67694307";
    applyUdevRules = true;
    closedFirmwareUpdates = true;
    # graphics.nvidia = true; # GT 710 (470 driver) incompatible with wlroots — no GBM support
    vulkan = false; # nouveau on Kepler has limited Vulkan support
    games = {
      enable = true;
      steam.enable = true;
      midtownMadness2.enable = true;
      qatanVoice.enable = true;
    };
    wireshark = true;
    niri.enable = true;
    sdr = true;
    localDevK8s = true;
    nebula.enable = true;
  };

  users.users.david = user-helpers.mkUserCfg {
    inherit pkgs;
    name = "david";
  };

  home-manager = user-helpers.mkHomeManager {
    inherit inputs;
    users = ["david"];
    isDesktop = true;
  };

  users.users.root.initialHashedPassword = "$6$z8fXf0P0ap18L20y$NCe1iQXlG.Rv.br/sAnj7cpIQk5pvpikddLfxQKebJU0xJhsGj9/Pyu.MQ2vW/9St7unvHQo5AoqsjUX8bqZl1";

  system.stateVersion = "24.11";
}
