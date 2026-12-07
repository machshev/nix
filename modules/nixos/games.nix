{
  config,
  lib,
  pkgs,
  ...
}:
with lib; {
  options = {
    machshev.games.enable = mkOption {
      type = types.bool;
      default = false;
      description = "Enable games.";
    };

    machshev.games.steam.enable = mkOption {
      type = types.bool;
      default = false;
      description = "Enable steam.";
    };

    machshev.games.midtownMadness2.enable = mkEnableOption "Midtown Madness 2 with Wine";

    # The host must be a recipient of secrets/mumble.yaml (see .sops.yaml).
    machshev.games.qatanVoice.enable = mkEnableOption "a ready-made Mumble entry for the qatan voice server";
  };

  config = lib.mkMerge [
    (mkIf config.machshev.games.midtownMadness2.enable {
      environment.systemPackages = [pkgs.machshev.midtown-madness-2];
      hardware.graphics.enable = true;

      # Midtown Madness 2 uses DirectPlay 4 for multiplayer.
      networking.firewall = {
        allowedTCPPortRanges = [
          {
            from = 2300;
            to = 2400;
          }
        ];
        allowedUDPPortRanges = [
          {
            from = 2300;
            to = 2400;
          }
        ];
        allowedTCPPorts = [47624];
        allowedUDPPorts = [47624];
      };
    })

    (mkIf config.machshev.games.qatanVoice.enable {
      # Shared voice chat password, so every player may read it.
      sops.secrets."mumble/password" = {
        sopsFile = ../../secrets/mumble.yaml;
        key = "password";
        mode = "0444";
      };

      # Add qatan to each user's Mumble server list, password included, so
      # joining is a double-click. Mumble keeps its servers in SQLite and
      # creates its tables with IF NOT EXISTS, so creating this one before
      # Mumble's first run is safe. An existing entry gets the current
      # password; anything else about it is left as the user set it.
      systemd.user.services.mumble-qatan = {
        description = "Add the qatan voice server to Mumble";
        wantedBy = ["default.target"];
        unitConfig.ConditionUser = "!@system";
        serviceConfig.Type = "oneshot";
        path = [pkgs.sqlite pkgs.gnused];
        script = ''
          dir="$HOME/.local/share/Mumble/Mumble"
          mkdir -p "$dir"
          q() { printf '%s' "$1" | sed "s/'/'''/g"; }
          pw=$(q "$(cat ${config.sops.secrets."mumble/password".path})")
          user=$(q "$USER")
          sqlite3 -cmd '.timeout 10000' "$dir/mumble.sqlite" <<SQL
          CREATE TABLE IF NOT EXISTS \`servers\` (\`id\` INTEGER PRIMARY KEY AUTOINCREMENT, \`name\` TEXT, \`hostname\` TEXT, \`port\` INTEGER DEFAULT 64738, \`username\` TEXT, \`password\` TEXT, \`url\` TEXT);
          UPDATE servers SET password = '$pw' WHERE hostname = 'qatan.lan' AND port = 64738;
          INSERT INTO servers (name, hostname, port, username, password)
            SELECT 'Luanti', 'qatan.lan', 64738, '$user', '$pw'
            WHERE NOT EXISTS (SELECT 1 FROM servers WHERE hostname = 'qatan.lan' AND port = 64738);
          SQL
        '';
      };
    })

    (mkIf config.machshev.games.enable {
      # Enable the uinput kernel module (required to create virtual controllers)
      boot.kernelModules = ["uinput"];

      environment.systemPackages = with pkgs; [
        (lunar-client.overrideAttrs (old: {
          # Minecraft 26.3 uses EGL through LWJGL on Wayland, even when SDL
          # falls back to XWayland. Keep SDL on EGL too so OpenGL can initialise.
          buildCommand =
            old.buildCommand
            + ''
              wrapProgram $out/bin/lunarclient --run '
                if [ "''${XDG_SESSION_TYPE:-}" = wayland ] && [ -n "''${WAYLAND_DISPLAY:-}" ]; then
                  export SDL_VIDEO_FORCE_EGL="''${SDL_VIDEO_FORCE_EGL-1}"
                fi
              '
            '';
        }))
        luanti-client
        # Voice chat for the Luanti server (see hosts/qatan/mumble.nix).
        mumble
        supertux
        supertuxkart
        mindustry
      ];

      # Mumble's PipeWire audio backend (its default when PipeWire runs) spins
      # in a realtime audio thread until the kernel's RLIMIT_RTTIME SIGKILLs
      # it, a second or so after it starts. Its PulseAudio backend, served by
      # pipewire-pulse, works. Mumble only saves settings that differ from
      # the default, so a missing audio system means PipeWire: fill that in
      # at login, leaving any choice the user made alone.
      systemd.user.services.mumble-audio-backend = {
        description = "Point Mumble at its PulseAudio backend";
        wantedBy = ["default.target"];
        unitConfig.ConditionUser = "!@system";
        serviceConfig.Type = "oneshot";
        path = [pkgs.jq pkgs.coreutils pkgs.diffutils];
        script = ''
          f="$HOME/.config/Mumble/Mumble/mumble_settings.json"
          mkdir -p "$(dirname "$f")"
          [ -s "$f" ] || echo '{"settings_version": 1}' > "$f"
          tmp=$(mktemp "$f.XXXXXX")
          if jq '.audio.input_system //= "PulseAudio" | .audio.output_system //= "PulseAudio"' "$f" > "$tmp"; then
            cmp -s "$f" "$tmp" || cat "$tmp" > "$f"
          fi
          rm -f "$tmp"
        '';
      };

      # Enable advanced drivers for Xbox-style controller profiles
      hardware.xpadneo.enable = true;
      hardware.uinput.enable = true;

      services.udev.packages = with pkgs; [
        game-devices-udev-rules
      ];

      networking.firewall.allowedUDPPorts = [
        2759 # superTuxKart
        20595 # 0ad
      ];

      networking.firewall.allowedTCPPorts = [
        6567 # Mindustry
      ];
    })

    (mkIf config.machshev.games.steam.enable {
      programs.steam = {
        enable = true;
      };

      environment.systemPackages = with pkgs; [
        steam-run
        gamemode
      ];
    })
  ];
}
