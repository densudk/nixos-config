{
  config,
  lib,
  ...
}:

let
  cfg = config.denis.strata;
  cdi = "nvidia-container-toolkit-cdi-generator.service";
in
{
  options.denis.strata = {
    enable = lib.mkEnableOption "on-demand Strata Qwen4 serving on NVIDIA via Podman";
    context = lib.mkOption {
      type = lib.types.enum [
        "128k"
        "256k"
      ];
      default = "256k";
      description = ''
        Maximum context window for the single Strata Qwen4 slot.

        "256k" (the default) is the full window; "128k" halves it when you
        want to leave more RAM and VRAM to the desktop.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion =
          config.virtualisation.podman.enable && config.virtualisation.oci-containers.backend == "podman";
        message = "denis.strata.enable requires Podman as the OCI container backend.";
      }
    ];

    hardware.nvidia-container-toolkit.enable = true;

    virtualisation.oci-containers.containers.strata-qwen4 = {
      # Strata v0.2.29 / CUDA 13, including the updated Qwen4 MTP layer support.
      image = "ghcr.io/niko1221/strata@sha256:a6a07436053436eda13ee8b6905b149ba6e466eb68a8a3180ee4f3238198cb8e";
      # Loading the model competes with the desktop for RAM and VRAM.
      autoStart = true;
      # LAN-facing (2026-12-09): was loopback-only, unreachable from other
      # machines. Unlike Ollama, Strata generates its own API key on first
      # start (stored in /data), so exposing it is safe. Port 8088 is opened
      # in the pc firewall; do not port-forward it.
      ports = [ "8088:8080" ];
      devices = [ "nvidia.com/gpu=0" ];
      volumes = [ "strata-qwen4:/data" ];
      extraOptions = [
        "--ulimit=memlock=-1:-1"
        "--shm-size=2g"
        "--stop-timeout=120"
      ];
      # Strata creates its own API key on first start and stores it in /data.
      environment = {
        FAMILY = "qwen4-35b-a3b";
        MODEL = "GSQ-RCO-IQ3_XXS";
        CONTEXT = cfg.context;
        KV = "q4_0";
        PARALLEL = "1";
        DRAFTING = "mtp";
        VISION = "cpu"; # Keep the picture reader off the RTX 5070.
        STRATA_SET = "STRATA_RAM_KEEP_GIB=8 ple-io=direct vram-reserve-mib=768";
      };
    };

    systemd.services.podman-strata-qwen4 = {
      after = [ cdi ];
      requires = [ cdi ];
      # Allow the upstream container's graceful stop to finish.
      serviceConfig.TimeoutStopSec = lib.mkForce 150;
    };
  };
}
