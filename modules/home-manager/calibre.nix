{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.machshev.calibre;

  # noDRM's maintained fork of DeDRM. The release zip bundles the plugin
  # zip that Calibre actually loads.
  dedrm = pkgs.stdenvNoCC.mkDerivation rec {
    pname = "calibre-dedrm-plugin";
    version = "10.0.9";
    src = pkgs.fetchurl {
      url = "https://github.com/noDRM/DeDRM_tools/releases/download/v${version}/DeDRM_tools_${version}.zip";
      hash = "sha256-1G5/+UpG3IceubfmOebaGIOCPNWp1wXVP1G9nCUaq9o=";
    };
    nativeBuildInputs = [pkgs.unzip];
    unpackPhase = "unzip $src";
    installPhase = "install -Dm644 DeDRM_plugin.zip $out/DeDRM_plugin.zip";
  };

  # 2207:0011 is Rockchip's generic MTP ID, which Calibre assumes is a
  # Supernote and so keeps its driveinfo/metadata files under Document/.
  # The Veidoo reader shares that ID but refuses folder creation at the SD
  # card root, so drop the rule and let Calibre write those files at the
  # storage root like any other Android device.
  calibre = pkgs.calibre.overrideAttrs (old: {
    postPatch =
      (old.postPatch or "")
      + ''
        substituteInPlace src/calibre/devices/mtp/defaults.py \
          --replace-fail "({'vendor': 0x2207, 'product': 0x0011}, supernote_settings)," ""
      '';
  });
in {
  options.machshev.calibre.enable = lib.mkEnableOption "Calibre with the DeDRM plugin";

  config = lib.mkIf cfg.enable {
    home.packages = [calibre];

    # Calibre keeps its plugin registry in a mutable JSON file, and DeDRM
    # stores its keys next to the plugin, so register the plugin rather than
    # symlinking it read-only. Re-run only when the pinned zip changes.
    home.activation.calibreDedrm = lib.hm.dag.entryAfter ["writeBoundary"] ''
      stamp="${config.xdg.configHome}/calibre/plugins/.dedrm-nix-source"
      if [ "$(cat "$stamp" 2>/dev/null)" != "${dedrm}" ]; then
        run ${calibre}/bin/calibre-customize -a ${dedrm}/DeDRM_plugin.zip
        run mkdir -p "$(dirname "$stamp")"
        run sh -c 'echo "$1" > "$2"' _ "${dedrm}" "$stamp"
      fi
    '';
  };
}
