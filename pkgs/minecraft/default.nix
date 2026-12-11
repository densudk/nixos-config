# `minecraft` — one command to start, stop and inspect the Paper server.
# Installed by modules/minecraft.nix (denis.minecraft.enable).
#
# The logic is minecraft.sh; this expression only pins the tools it shells out
# to and bakes in the unit name, port and idle window, so the command behaves
# the same from the desktop shell and from SSH into the headless profile.
{
  pkgs,

  # System unit this command drives. Not called `unit`: callPackage fills any
  # unsupplied parameter from the package set, and `pkgs.unit` is a removed
  # package that throws.
  serviceName ? "minecraft-server",
  # Game port, used for "is it up" and for counting online players.
  port,
  # Minutes without a player connection before idle-check stops the server.
  idleAfter,
}:

pkgs.writeShellApplication {
  name = "minecraft";

  # `sudo` is deliberately NOT listed: the wrapper's PATH would then put the
  # plain store sudo ahead of the setuid one in /run/wrappers/bin, and that
  # binary cannot escalate. The CLI relies on the shell's own PATH for it.
  runtimeInputs = with pkgs; [
    coreutils # date, sleep, wc, mkdir, rm — also needed when the idle unit runs
    iproute2 # ss: port listening, established connections
    systemd # systemctl, journalctl
  ];

  runtimeEnv = {
    MINECRAFT_UNIT = serviceName;
    MINECRAFT_PORT = toString port;
    MINECRAFT_IDLE_AFTER = toString idleAfter;
  };

  text = builtins.readFile ./minecraft.sh;
}
