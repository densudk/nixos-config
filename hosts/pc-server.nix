{
  inputs,
  lib,
  pkgs,
  ...
}:

{
  # A clean boot profile, not the desktop configuration with GDM turned off.
  imports = [
    ./pc-common.nix
    ./pc-hardware.nix
    ../modules/boot.nix
    ../modules/nix.nix
    ../modules/locale.nix
    ../modules/minecraft.nix
    ../modules/strata.nix
  ];

  system.stateVersion = "25.05";
  nixpkgs.config.allowUnfree = true;
  boot.kernelPackages = pkgs.linuxPackages_latest;
  systemd.defaultUnit = "multi-user.target";
  services.logind.settings.Login.IdleAction = "ignore";

  networking = {
    hostName = "pc";
    networkmanager.enable = true;
    firewall = {
      enable = true;
      interfaces.eno1.allowedTCPPorts = [
        8088 # Strata Qwen4 LLM server (API-key protected)
        8096 # Jellyfin HTTP
        8920 # Jellyfin HTTPS
        25565 # Minecraft Java; do not port-forward this offline-mode server.
      ];
    };
  };
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  users.users.denis = {
    isNormalUser = true;
    uid = 1000;
    description = "denis";
    extraGroups = [
      "wheel"
      "networkmanager"
    ];
    shell = pkgs.zsh;
  };
  programs.zsh.enable = true;
  environment.systemPackages = [
    inputs.pi.packages.${pkgs.stdenv.hostPlatform.system}.default
    pkgs.jq
    pkgs.ripgrep
    pkgs.tmux
  ];

  # The desktop user has linger and enabled private services in their home
  # (including a second Jellyfin). Keep that user manager off in this boot
  # profile, including on SSH login; all server workloads use system units.
  systemd.services."user@1000".enable = false;

  denis.minecraft = {
    enable = true;
    openFirewall = false; # Only open the port on eno1 above.
  };
  # Preserve the ownership of the existing world when NixOS recreates the
  # service account, rather than allocating IDs in the smaller profile.
  users.users.minecraft.uid = 985;
  users.groups.minecraft.gid = 978;
  systemd.services.minecraft-server.wantedBy = lib.mkForce [ ];

  # Strata runs at the 256k default; no context override here.
  denis.strata.enable = true;
  virtualisation.podman.enable = true;
  virtualisation.oci-containers = {
    backend = "podman";
    containers.jellyfin = {
      autoStart = false;
      # Match the image currently in use by the desktop's rootless Compose
      # service. This container runs as the owner of the same bind mounts.
      image = "docker.io/jellyfin/jellyfin@sha256:357724bf0ae27a672c7cbaa899db2d9abeb13dbd8657ccce750258a4c059d037";
      user = "1000:100";
      ports = [
        "8096:8096"
        "8920:8920"
      ];
      volumes = [
        "/home/denis/jellyfin/config:/config"
        "/home/denis/jellyfin/cache:/cache"
        "/home/denis/jellyfin/media:/media"
      ];
      environment = {
        TZ = "Europe/Moscow";
        JELLYFIN_PublishedServerUrl = "https://jellyfin.sudakov.site";
      };
    };
  };
  # Do not let Jellyfin start against the empty directory beneath the loop mount.
  fileSystems."/home/denis/jellyfin/media".options = [ "noauto" ];
  systemd.services.podman-jellyfin.unitConfig.RequiresMountsFor = "/home/denis/jellyfin/media";
}
