{
  config,
  lib,
  pkgs,
  ...
}:
with lib; {
  options = {
    machshev.sound = mkOption {
      type = types.bool;
      default = true;
      description = "Enable sound";
    };
  };

  config = mkIf config.machshev.sound {
    # Bluetooth
    services.blueman.enable = true;

    hardware.bluetooth = {
      enable = true;
      powerOnBoot = true;
      package = pkgs.bluez.overrideAttrs (old: rec {
        version = "5.85";
        src = pkgs.fetchurl {
          url = "mirror://kernel/linux/bluetooth/bluez-${version}.tar.xz";
          # You'll need the correct hash — run the build once to get it, or use the one below if it matches
          sha256 = "sha256-rQKOSSVLxFUaE/CP55BMY9ArplDXe+iuFbs7CgrZSm8="; # placeholder — replace after first failure
        };
        patches = [];
      });
    };

    # Enable sound with pipewire.
    security.rtkit.enable = true;
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      alsa.support32Bit = true;
      pulse.enable = true;
    };
    # JACK apps run via `pw-jack <app>` rather than a global LD_LIBRARY_PATH.
    environment.systemPackages = [config.services.pipewire.package.jack];

    services.pipewire.extraConfig.pipewire."92-low-latency" = {
      "context.properties" = {
        "default.clock.rate" = 48000;
        "default.clock.allowed-rates" = [48000 44100 88200 96000 192000];
        "default.clock.quantum" = 2048;
        "default.clock.min-quantum" = 1024;
        "default.clock.max-quantum" = 4096;
      };
    };

    # The X11 bell module segfaults PipeWire whenever sway's on-demand Xwayland
    # exits, dropping every audio stream (e.g. mid video call).
    services.pipewire.extraConfig.pipewire."93-no-x11-bell" = {
      "context.properties"."module.x11.bell" = false;
    };

    services.pipewire.wireplumber.extraConfig."10-bluetooth" = {
      "monitor.bluez.properties" = {
        "bluez5.roles" = ["a2dp_sink" "a2dp_source" "hsp_hs" "hsp_ag" "hfp_hf" "hfp_ag"];
        "bluez5.enable-sbc-xq" = true;
        "bluez5.enable-msbc" = true;
        "bluez5.enable-hw-volume" = true;
      };
    };
  };
}
