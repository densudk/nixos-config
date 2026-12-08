{
  # The desktop and server boot profiles use the same GPU and on-disk data.
  hardware.nvidia = {
    open = true;
    powerManagement.enable = true;
  };
  services.xserver.videoDrivers = [ "nvidia" ];

  # Keep one Paper configuration for the existing world in /var/lib/minecraft.
  denis.minecraft = {
    memory = "6G";
    motd = "denis's pc";
    onlineMode = false;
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
