# Clock whose tooltip shows last, this and next month. Waybar's own clock module
# can only show a single month or the whole year.
{pkgs}: let
  script = pkgs.writeShellScript "waybar-clock" ''
    PATH=${pkgs.lib.makeBinPath (with pkgs; [coreutils gnused jq util-linux])}
    calendar=$(cal -3 --sunday --week --color=always | sed -E \
      -e 's/ +$//' \
      -e 's/\x1b\[7m/<span color="#ff6699"><b><u>/g' \
      -e 's/\x1b\[(0|27)?m/<\/u><\/b><\/span>/g' \
      -e '1s/.*/<span color="#ffead3"><b>&<\/b><\/span>/' \
      -e '2s/.*/<span color="#ffcc66"><b>&<\/b><\/span>/')
    jq -nc --arg text "$(date +%H:%M)" --arg alt "$(date +%F)" \
      --arg tooltip "<tt>$calendar</tt>" '$ARGS.named'
  '';
in {
  exec = "${script}";
  return-type = "json";
  interval = 5;
  format = "{text}";
  # Click to toggle the date
  format-alt = "{alt}";
}
