{
  # The desktop and server boot profiles use the same GPU and on-disk data.
  hardware.nvidia = {
    open = true;
    powerManagement.enable = true;
  };
  services.xserver.videoDrivers = [ "nvidia" ];

  # Keep one Paper configuration for the existing world in /var/lib/minecraft.
  # The server is on demand: it does not come up at boot, and it stops itself
  # once nobody has been connected for 10 minutes, so an unused world costs
  # nothing. `minecraft on` / `minecraft off` drive it by hand.
  denis.minecraft = {
    memory = "6G";
    motd = "denis's pc";
    onlineMode = false;
    autoStart = false;
    idleShutdown.enable = true;
  };

  fileSystems."/home/denis/jellyfin/media" = {
    device = "/home/denis/jellyfin/media.img";
    fsType = "ext4";
    options = [
      "loop"
      "noatime"
    ];
  };
}
