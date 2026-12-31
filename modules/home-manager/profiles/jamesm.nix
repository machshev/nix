{pkgs, ...}: {
  imports = [
    # ../cad.nix
    ../ai.nix
    ../calibre.nix
    ../dev.nix
    ../dictation.nix
    ../fish.nix
    ../idle-lock.nix
    ../internet.nix
    #./office.nix
    ../starship
    ../sway.nix
    ../niri.nix
    ../term.nix
  ];

  machshev.niri.enable = true;
  machshev.dictation.enable = true;

  home.stateVersion = "24.11"; # Please read the comment before changing.

  dconf.settings = {
    "org/virt-manager/virt-manager/connections" = {
      autoconnect = ["qemu:///system"];
      uris = ["qemu:///system"];
    };
  };

  # Home Manager is pretty good at managing dotfiles. The primary way to manage
  # plain files is through 'home.file'.
  home.file = {
  };

  # gh extensions, linked where gh looks for them. Not `programs.gh`, which
  # would take over ~/.config/gh/config.yml.
  xdg.dataFile."gh/extensions/gh-stack/gh-stack".source = "${pkgs.gh-stack}/bin/gh-stack";

  home.sessionVariables = {
    EDITOR = "nvim";
  };

  # The home.packages option allows you to install Nix packages into your
  # environment.
  home.packages = with pkgs; [
    taskwarrior3
    wireguard-tools
  ];

  programs.git = {
    enable = true;
    settings.user = {
      email = "james.mccorrie@lowrisc.org";
      name = "David James McCorrie";
      # signing.key = "GPG-KEY-ID";
      # signing.signByDefault = true;
    };
  };

  # Let Home Manager install and manage itself.
  programs.home-manager.enable = true;
}
