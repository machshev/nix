{config, ...}: {
  # Voice chat to go with the Luanti server. Luanti has no voice of its own,
  # so players run a Mumble client next to the game: Mumble on NixOS and
  # Windows, Mumla on Android (keeps talking while Luanti is in front), and
  # Mumble or Mumblefy on iPad (both are old, so check they still work on
  # newer iPadOS). Players connect to this host on port 64738 with any name
  # and the server password. For remote players, forward TCP and UDP 64738 on
  # the router as well.
  sops.secrets."mumble/password" = {
    sopsFile = ../../secrets/mumble.yaml;
    key = "password";
  };
  sops.templates."murmur.env" = {
    content = "MURMURD_PASSWORD=${config.sops.placeholder."mumble/password"}";
    restartUnits = ["murmur.service"];
  };

  services.murmur = {
    enable = true;
    openFirewall = true;
    # The port is open to the internet, so require the shared password.
    password = "$MURMURD_PASSWORD";
    environmentFile = config.sops.templates."murmur.env".path;
    welcometext = "Voice chat for the Luanti server.";
    users = 20;
    # Opus at a good quality is ~72 kbit/s per speaker; this leaves headroom.
    bandwidth = 130000;
  };
}
