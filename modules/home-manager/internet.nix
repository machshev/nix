{pkgs, ...}: let
  # Firefox, set to unload unused tabs when memory runs low.
  firefoxWithPolicies = pkgs.firefox.override {
    extraPolicies.Preferences."browser.tabs.unloadOnLowMemory" = {
      Value = true;
      Status = "default";
    };
  };

  # Start Firefox in its own systemd scope with a memory cap. Above MemoryHigh
  # the kernel pushes Firefox's memory out to swap; at MemoryMax it kills the
  # largest content process, so a tab crashes instead of the whole desktop
  # slowing down. Percentages are of physical RAM, so the cap suits each machine.
  firefoxLauncher = pkgs.writeShellScriptBin "firefox" ''
    exec ${pkgs.systemd}/bin/systemd-run --user --scope --quiet --collect \
      --unit="firefox-$$" \
      -p MemoryHigh=20% -p MemoryMax=30% \
      ${firefoxWithPolicies}/bin/firefox "$@"
  '';

  # The launcher replaces bin/firefox; the .desktop file runs `firefox` from
  # PATH, so menus, keybindings and opened links all go through it.
  firefox = pkgs.symlinkJoin {
    name = "firefox-memory-limited";
    paths = [firefoxLauncher firefoxWithPolicies];
  };
in {
  home.packages = [
    firefox
    pkgs.google-chrome
    pkgs.vlc
  ];
}
