{pkgs, ...}: let
  # Firefox, set to unload unused tabs when memory runs low.
  firefoxWithPolicies = pkgs.firefox.override {
    extraPolicies.Preferences."browser.tabs.unloadOnLowMemory" = {
      Value = true;
      Status = "default";
    };
    # Collect JS garbage sooner: run a GC when the heap reaches 1.2x (not
    # 1.5x, or 3x for small heaps) of what survived the last one. Policies
    # can't set javascript.* prefs, so these go through autoconfig; as
    # defaults they can still be changed in about:config.
    extraPrefs = ''
      defaultPref("javascript.options.mem.gc_low_frequency_heap_growth", 120);
      defaultPref("javascript.options.mem.gc_high_frequency_large_heap_growth", 120);
      defaultPref("javascript.options.mem.gc_high_frequency_small_heap_growth", 150);
    '';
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
