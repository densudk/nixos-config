{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.denis.minecraft;

  # Fixed by nixpkgs' minecraft-server module; the CLI and the sudo rule below
  # both have to name it exactly.
  unit = "minecraft-server";

  # `minecraft on|off|status|logs` — see pkgs/minecraft/.
  package = pkgs.callPackage ../pkgs/minecraft {
    serviceName = unit;
    inherit (cfg) port;
    idleAfter = cfg.idleShutdown.after;
  };
in
{
  # ── Minecraft Java server (Paper) ─────────────────────
  # Runs as the `minecraft` system user via systemd, world data in
  # /var/lib/minecraft, logs in the journal. Declarative: server.properties
  # is generated from this file on every start, so port/MOTD/online-mode are
  # changed here and take effect on restart, never by hand.
  options.denis.minecraft = {
    enable = lib.mkEnableOption "the Minecraft Java server (Paper, systemd-managed)";

    port = lib.mkOption {
      type = lib.types.port;
      default = 25565;
      description = "TCP + UDP port the server listens on.";
    };

    memory = lib.mkOption {
      type = lib.types.str;
      default = "4G";
      example = "8G";
      description = "JVM heap, passed as both -Xms and -Xmx.";
    };

    motd = lib.mkOption {
      type = lib.types.str;
      default = "nixos";
      description = "Line shown in the client's server list.";
    };

    maxPlayers = lib.mkOption {
      type = lib.types.ints.positive;
      default = 8;
      description = "max-players in server.properties.";
    };

    onlineMode = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Check players against Mojang's session servers. Set to false when the
        clients use offline accounts (TLauncher, Prism's "Offline" account):
        anyone who can reach the port then joins under any name, so keep it
        behind a VPN instead of a public port forward.
      '';
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Open `port` in the NixOS firewall.";
    };

    whitelist = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example = { denis = "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"; };
      description = ''
        Usernames mapped to Minecraft UUIDs, written to whitelist.json. Only
        takes effect with `serverProperties.white-list = true`. Offline
        accounts have derived UUIDs, so for those leave this empty and add
        players in-game with /whitelist add instead.
      '';
    };

    autoStart = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether the server comes up at boot. With false it only runs when
        `minecraft on` asks for it, so a reboot never leaves the JVM ticking
        a world nobody is in.
      '';
    };

    idleShutdown = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Stop the server by itself once no one has been connected for `after`
          minutes. A timer counts established TCP connections on the game port;
          server-list pings are UDP, so they never count and an idle world
          costs nothing. The clock restarts with every start, so a server that
          was just launched is never stopped while it is still loading.
        '';
      };

      after = lib.mkOption {
        type = lib.types.ints.positive;
        default = 10;
        description = "Minutes without a player connection before the server is stopped.";
      };

      interval = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1;
        description = "Minutes between idle checks.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    services.minecraft-server = {
      enable = true;
      eula = true; # the module refuses to start without it

      # Paper is a drop-in for the vanilla jar and exposes the same
      # bin/minecraft-server entrypoint the module expects. It bundles its
      # own headless JRE, so nothing is added to the system java.
      package = pkgs.papermc;

      dataDir = "/var/lib/minecraft";
      inherit (cfg) openFirewall whitelist;
      declarative = true;

      jvmOpts = "-Xms${cfg.memory} -Xmx${cfg.memory} -XX:+UseG1GC";

      serverProperties = {
        server-port = cfg.port;
        motd = cfg.motd;
        max-players = cfg.maxPlayers;
        online-mode = cfg.onlineMode;
        # 1.19+ drops clients that send no chat signature; Paper refuses to
        # boot with a secure profile required while online-mode is off.
        enforce-secure-profile = false;

        difficulty = "normal";
        gamemode = "survival";
        view-distance = 10;
        simulation-distance = 8;
        spawn-protection = 0;
        white-list = false;
      };
    };

    environment.systemPackages = [ package ];

    # Starting and stopping a system unit is a root operation, and a password
    # prompt on every `minecraft off` is the friction this is meant to remove.
    # Wheel members therefore get NOPASSWD for exactly these three verbs on
    # exactly this unit. sudo takes the *last* matching rule and NixOS writes
    # user rules after its `%wheel ALL` default, so this one wins. Both path
    # forms are listed because sudo may compare the path as typed or the store
    # path the symlink resolves to; if neither ever matches, sudo falls back to
    # asking for the password and the command still works.
    security.sudo.extraRules = [
      {
        groups = [ "wheel" ];
        commands = lib.flatten (
          map (verb: [
            {
              command = "/run/current-system/sw/bin/systemctl ${verb} ${unit}";
              options = [ "NOPASSWD" ];
            }
            {
              command = "${config.systemd.package}/bin/systemctl ${verb} ${unit}";
              options = [ "NOPASSWD" ];
            }
          ]) [ "start" "stop" "restart" ]
        );
      }
    ];

    # autoStart = false drops nixpkgs' multi-user.target want: the server then
    # stays down across reboots until something runs `minecraft on`.
    systemd.services.minecraft-server.wantedBy = lib.mkForce (
      lib.optionals cfg.autoStart [ "multi-user.target" ]
    );

    # Idle watchdog: `minecraft off` stays the way to keep it up on purpose.
    systemd.services.minecraft-server-idle = lib.mkIf cfg.idleShutdown.enable {
      description = "Stop ${unit} after ${toString cfg.idleShutdown.after} minutes without players";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${package}/bin/minecraft idle-check";
      };
    };

    systemd.timers.minecraft-server-idle = lib.mkIf cfg.idleShutdown.enable {
      description = "Check whether ${unit} has been idle";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnUnitActiveSec = "${toString cfg.idleShutdown.interval}min";
        AccuracySec = "10s";
      };
    };

    # nixpkgs' sandbox deny-lists the @chown syscall group, but Paper's server
    # thread calls fchown() while loading the world. The seccomp filter kills it
    # with SIGSYS before the port is ever bound (kernel audit: type=1326 sig=31
    # syscall=93, comm="Server thread"), so the unit crash-loops and 25565 never
    # listens. systemd merges repeated SystemCallFilter= lines in order, so
    # re-allowing @chown after the denial undoes exactly that one entry and
    # leaves the rest of the hardening intact. Safe here: the service runs as
    # the unprivileged `minecraft` user, and an unprivileged fchown can only
    # re-group a file the caller already owns.
    systemd.services.minecraft-server.serviceConfig.SystemCallFilter = [ "@chown" ];
  };
}
