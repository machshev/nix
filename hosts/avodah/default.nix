{
  inputs,
  pkgs,
  pkgs-unstable,
  user-helpers,
  ...
}: {
  imports = [
    # ./fs.nix # migrate to disko if reformatting at some point
    ./hardware-configuration.nix

    {config.facter.reportPath = ./facter.json;}
    inputs.nixos-facter-modules.nixosModules.facter
    inputs.lowrisc-it.nixosModules.lowrisc

    # Meteor Lake NPU: the userspace driver lets OpenVINO dictate on it, for
    # comparison with whisper.cpp on the iGPU (`voxtype-engine` switches).
    {
      hardware.cpu.intel.npu.enable = true;
      # nixpkgs' driver lacks the compiler that builds models for the NPU
      hardware.graphics.extraPackages = [pkgs.machshev.intel-npu-compiler];
      assertions = [
        {
          assertion = pkgs.intel-npu-driver.version == pkgs.machshev.intel-npu-compiler.version;
          message = "intel-npu-driver is ${pkgs.intel-npu-driver.version}; bump pkgs/intel-npu-compiler to match";
        }
      ];

      home-manager.users.jamesm.machshev.dictation = {
        openvino.enable = true;
        streaming = true;
        languages = ["en" "he"];
      };
      home-manager.users.jamesm.machshev.calibre.enable = true;
    }
  ];

  machshev = {
    hostName = "avodah";
    machineID = "50056b9ffefaf919166d579d676a9115";
    applyUdevRules = true;
    btrfs = true;
    autoupdate = {
      enable = false;
    };
    closedFirmwareUpdates = true;
    networkWait = false;
    wireshark = true;
    sdr = true;
    graphics = {
      enable = true;
      intel = true;
    };
    niri.enable = false; # Currently not working due to upstream issues
    printing = true;
    localDevK8s = false;
    # Coexists with the other overlay on this machine: separate service, tun
    # device and ephemeral port, and non-overlapping address ranges.
    nebula.enable = true;
  };

  lowrisc = {
    identity = "james.mccorrie@lowrisc.org";
    auth.gcloudCli.enable = true;
    configSync.enable = true;
    nebula = {
      enable = true;
      # Run Nebula with the cross-platform agent instead of lowrisc-nebula. See
      # lowrisc-it doc/nebula/agent.md.
      agent.enable = true;
    };
    tools = {
      enable = true;
      admin.enable = true;
    };
    applyUdevRules = true;
    faillock.enable = true;
    inactivity_lock = {
      enable = true;
      desktop = "manual";
      disclaimer = "I have manually set up an inactivity lockout";
    };
    itPolicy.workstation = true;
    kubeAuthPlugin.enable = true;
    network = true;
    nixRegistry.enable = true;
    usePublicCache = true;
  };

  users.users.jamesm = user-helpers.mkUserCfg {
    inherit pkgs;
    name = "jamesm";
  };

  home-manager = user-helpers.mkHomeManager {
    inherit inputs;
    users = ["jamesm"];
    isDesktop = true;
  };

  # gutenprint provides the Canon PIXMA MX420 driver; the printer has no
  # IPP-USB interface, so it cannot use the driverless "everywhere" PPD.
  services.printing.drivers = [pkgs.hplip pkgs.gutenprint];

  services.clamav = {
    daemon.enable = true;
    updater.enable = true;
    clamonacc.enable = true;

    daemon.settings = {
      DetectPUA = true;
      OnAccessPrevention = true;
      OnAccessExtraScanning = true;
      OnAccessIncludePath = "/home/jamesm/Downloads";
    };
  };

  system.autoUpgrade = {
    enable = true;
    flake = inputs.self.outPath;
    flags = [
      "--update-input"
      "nixpkgs"
      "--commit-lock-file"
      "-L" # print build logs
    ];
    dates = "02:00";
    randomizedDelaySec = "45min";
  };

  programs._1password.enable = true;
  programs._1password-gui = {
    enable = true;
    polkitPolicyOwners = ["jamesm"];
  };

  environment.systemPackages =
    (with pkgs; [
      pam_u2f
      yubikey-manager
      age-plugin-yubikey
    ])
    ++ (with pkgs-unstable; [
      sops
    ]);

  security.pam.u2f = {
    enable = true;
    settings = {
      origin = "pam://localhost";
      cue = true;
      pinverification = 1;
      authfile = pkgs.writeText "u2f_keys" ''
        jamesm:UecSnWDSAMaoK3UWMcypYgOe5m6Ev0mDk4rMjI6jhWpIKFG0iXhM0hoOZE8xphiLJfR99ko2fNELx4/eysJ2lQ==,B7+dCFExwu7pA3/WUOb2hHZn3hTBJXtWbbAR87zJ/3phAWMd6OebApBeWZ2kryf7zWLrsnyVqntflPHY7lNJ3g==,es256,+presence:GmiImXHt5/aCrWi0vRjAKSS0zbuioJuwe8urks2mYV9/tnCFMVIwNzwAyJCu2XTfQQI/34c+odR1ZWtFnLVxEA==,wdzHy7/T+KrGgqurMJHhwpfylIqHFOye57rJwlqeT4oVdU/qHrYAM7JyPPLA0QcayL8yTa8x15N35RWsqhzh0Q==,es256,+presence
      '';
    };
  };

  # Enable u2f sudo authentication and prevent password sudo
  security.pam.services.sudo.u2fAuth = true;
  security.pam.services.sudo.unixAuth = false;
  security.pam.services.polkit-1.u2fAuth = true;
  security.pam.services.polkit-1.unixAuth = false;

  services.pcscd.enable = true;

  systemd.services.NetworkManager-wait-online.enable = false;
  systemd.network.wait-online.anyInterface = true;

  # NetworkManager (enabled by GNOME) owns the physical interfaces here. Stop
  # facter/networkd from also running DHCP on them, otherwise the two daemons
  # fight over the same addresses and routes, causing periodic connection drops.
  facter.detected.dhcp.enable = false;
  networking.useDHCP = false;

  system.stateVersion = "24.11";
}
