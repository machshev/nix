{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
with lib; {
  imports = [
    inputs.sops-nix.nixosModules.sops
  ];

  options = {};

  config = mkMerge [
    (mkIf (!config.machshev.server) {
      services.gnome.gnome-keyring.enable = true;
      security.pam.services.gdm.enableGnomeKeyring = true;
      security.pam.services.gdm-password.enableGnomeKeyring = true;
      programs.seahorse.enable = true;

      security.polkit.enable = true;

      services.fprintd.enable = true;

      # swaylock only starts PAM once Enter is pressed: a correct password
      # unlocks at once, an empty one falls through to the fingerprint reader.
      # `login` stays last as it carries the faillock rules on some hosts, and
      # ends the stack on failure. fprintAuth has no effect alongside `text`.
      security.pam.services.swaylock.text = ''
        auth sufficient ${config.security.pam.package}/lib/security/pam_unix.so nodelay
        auth sufficient ${config.services.fprintd.package}/lib/security/pam_fprintd.so max-tries=1 timeout=10
        auth include login
      '';

      environment.systemPackages = with pkgs; [
        polkit
        polkit_gnome
      ];

      environment.pathsToLink = [
        "/libexec"
      ];

      programs.gnupg.agent = {
        enable = true;
        enableSSHSupport = true;
      };

      # gcr's ssh-agent wrapper otherwise races gpg-agent for SSH_AUTH_SOCK
      # and wins, so gpg-agent's passphrase cache never gets used.
      systemd.user.services.gcr-ssh-agent.enable = false;
      systemd.user.sockets.gcr-ssh-agent.enable = false;

      services.pcscd.enable = true;
    })
    {
      sops = {
        # Use age (ED25519) instead of gpg (RSA)
        gnupg.sshKeyPaths = [];
      };
    }
  ];
}
