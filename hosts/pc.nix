{
  pkgs,
  ...
}:

{
  # ╔══════════════════════════════════════════════════════════╗
  # ║  PC — Desktop (AMD Ryzen + NVIDIA RTX 5070 / Blackwell)  ║
  # ╚══════════════════════════════════════════════════════════╝
  # Desktop defaults; shared machine settings also apply to the server profile.
  imports = [
    ./pc-common.nix
    ../modules/shared.nix
  ];

  specialisation.server = {
    inheritParentConfig = false;
    configuration.imports = [ ./pc-server.nix ];
  };

  # ── Host identity ─────────────────────────────────────
  denis.hostName = "pc";

  # ── Firewall ─────────────────────────────────────────
  # Re-enabled 2026-11-21: it had been off since 2026-08-31 and the box
  # was getting hammered from the internet (unauthenticated Ollama on
  # :11434). Shared defaults (SSH, marimo, KDE Connect) are in
  # modules/network.nix; host-specific LAN ports are opened below.
  denis.firewall.enable = true;

  # LAN-facing ports this host publishes. These are opened on every
  # interface, so make sure the router does NOT port-forward them, or
  # they are reachable from the internet again.
  networking.firewall.allowedTCPPorts = [
    8080 # linkers demo (systemd user service)
    8000 # phonon dictation ASR container
    8088 # strata Qwen4 LLM server (API-key protected)
    8096 # Jellyfin
    8920 # Jellyfin (transcode/HTTPS)
    25565 # Minecraft
  ];

  # ── Kernel / routing ──────────────────────────────────
  denis.latestKernel = true;
  denis.ipForward = true;

  # ── Feature toggles ───────────────────────────────────
  denis.docker.enable = false;
  denis.podman.enable = true;
  denis.gaming.enable = true;
  denis.xray.enable = true;
  denis.happ.enable = true;
  denis.wakeOnLan.enable = true;

  denis.wakeOnLan.ethernetInterface = "eno1";
  denis.tmux.enable = true;
  denis.voiceTyping.enable = false;
  denis.goproWebcam.enable = true; # GoPro HERO9 as /dev/video42
  denis.strata.enable = true;

  # ── VPN passthrough ───────────────────────────────────
  # Happ's TUN takes the default route and installs a catch-all policy rule
  # (pref 9002, its own table), so even a route in `main` is bypassed. The
  # mason and tanya stacks each run a sing-box `vpn` sidecar whose own
  # upstream is that VLESS server; through Happ's tunnel it is unreachable,
  # the sidecar stalls and both Telegram bots stop polling (2026-10-27,
  # 23 minutes). The LAN and the podman bridges go the same way, which is
  # what `localNetworks` covers.
  #
  # These three are the servers `deploy/vpn/config.json` lists in
  # ~/dev/mason and ~/dev/mason-tanya (its `auto` urltest group picks among
  # them), so all of them have to stay off the tunnel: one left inside it
  # stalls the sidecar the moment urltest selects it. 109.73.192.226 is
  # tw2.flexiona.net, resolved because the option takes addresses.
  denis.vpnPassthrough = {
    enable = true;
    destinations = [
      "147.45.175.99"
      "109.73.192.226"
      "89.169.46.158"
    ];
  };

  # ── Minecraft server (Paper, port 25565) ──────────────
  # Keep the server off on the desktop. The headless boot profile can start it.
  denis.minecraft.enable = false;

  # ── Agent computer use ────────────────────────────────
  # agent-desktop reads app accessibility trees (AT-SPI) so an agent can
  # drive the desktop by ref instead of by pixel.
  denis.agentDesktop.enable = true;

  # ── PC-only user packages ─────────────────────────────
  denis.userPackages = with pkgs; [
    libreoffice
    # Unfree + FHS-wrapped; the installer is fetched from Blackmagic at
    # build time (~4 GB), so the first rebuild that includes it is slow.
    # GPU acceleration uses the NVIDIA driver's CUDA libs via
    # addDriverRunpath — nothing extra to configure here.
    davinci-resolve
    gnomeExtensions.control-monitor-brightness-and-volume-with-ddcutil
    # Minecraft Java client. nixpkgs' Prism Launcher with the EGL setup the
    # 26.3 renderer needs on NVIDIA/Wayland (see ../pkgs/prismlauncher.nix).
    # The desktop's Minecraft server is offline-mode, so the client joins
    # with Prism's "Offline" account and no Microsoft login.
    (pkgs.callPackage ../pkgs/prismlauncher.nix { })
  ];

  # ── Ollama (local LLM server, CUDA on the RTX 5070) ──
  # Loopback only: the API is unauthenticated, and binding 0.0.0.0 left it
  # reachable from the internet (random hosts were using it). Local clients
  # (pi: ~/.pi/agent/models.json, mason) talk to 127.0.0.1:11434.
  services.ollama = {
    enable = false;
    package = pkgs.ollama-cuda;
    host = "127.0.0.1";
  };

  # ── Phonon-2 dictation ASR (mason's web client) ────────
  # The OpenAI-compatible speech server the dictation button posts to:
  # POST http://<page host>:8000/v1/audio/transcriptions (multipart).
  # The model (~164 MB) is fetched from Hugging Face on first start and
  # kept in the phonon-cache volume. CPU-only; no GPU needed.
  # NOTE: bound to all interfaces; port 8000 is opened for LAN use in the
  # firewall block above. It is unauthenticated — do not port-forward it.
  virtualisation.oci-containers = {
    backend = "podman";
    containers.phonon = {
      image = "ghcr.io/fermionresearch/phonon-cpu:2.0.9";
      cmd = [
        "serve"
        "phonon-2"
        "--host"
        "0.0.0.0"
        "--cors"
      ];
      ports = [ "8000:8000" ];
      volumes = [ "phonon-cache:/home/phonon/.cache" ];
    };
  };

  # nvcc only generates device code for the 5070 (Blackwell, sm_120).
  # Without this, ollama-cuda builds llama.cpp for all 9 supported
  # architectures (sm_75 … sm_121), which is the bulk of the build time.
  # Note: the resulting binary targets sm_120 only — it would not run on
  # the g14's RTX 3050 (sm_86) if ollama were ever enabled there.
  nixpkgs.config.cudaCapabilities = [ "12.0" ];
}
