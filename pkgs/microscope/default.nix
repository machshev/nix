{
  writeShellApplication,
  coreutils,
  gawk,
  mpv,
}:
writeShellApplication {
  name = "microscope";
  # nmcli comes from the host, so that it matches the running NetworkManager.
  runtimeInputs = [coreutils gawk mpv];
  text = builtins.readFile ./microscope.sh;
}
