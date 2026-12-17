# The node agent's unit, its file and its slices, as install.sh writes them on other Linux, with
# the hypervisor and the guest files from the release, never from nixpkgs.
{
  config,
  lib,
  options,
  pkgs,
  utils,
  ...
}:

let
  cfg = config.services.holy-ci;
  derived = import ./derived.nix { inherit config lib options; };
  package = cfg.finalPackage;

  nodeFile = import ./settings.nix { inherit pkgs package; } {
    name = "node.yaml";
    settings = derived.nodeSettings;
    checkFlags = [ "--node" ];
  };

  # systemd.slices takes a slice's name without its suffix.
  sliceUnit = lib.removeSuffix ".slice";
in
{
  config = lib.mkIf (cfg.enable && cfg.node.enable) {
    environment.etc."holy-ci/node.yaml".source = nodeFile;

    # The VMs' slice exists from boot; the agent sets its limits at each start. The agent and its
    # caches have a slice of their own (platform.md section 9), so the VMs' budget is theirs alone.
    systemd.slices.${sliceUnit derived.vmSlice} = {
      description = "HolyCI's VMs";
      wantedBy = [ "multi-user.target" ];
    };
    systemd.slices."holy\\x2dci\\x2dagent" = {
      description = "HolyCI's node agent and its caches";
    };

    systemd.services.holy-ci-node = {
      description = "HolyCI node";
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      # The agent reads node.yaml only at start. A VM is its own unit, so a restart ends no run.
      restartTriggers = [ nodeFile ];
      path = [
        pkgs.erofs-utils
        pkgs.nftables
        pkgs.iproute2
        config.systemd.package
      ]
      # The agent keeps Docker's iptables chain open to the VMs when the host has one.
      ++ lib.optional (
        config.networking.firewall.enable && !config.networking.nftables.enable
      ) config.networking.firewall.package;
      serviceConfig = {
        ExecStart = utils.escapeSystemdExecArgs [
          "${package}/bin/holy-ci"
          "node"
          "--node-config"
          "/etc/holy-ci/node.yaml"
          "--data-dir"
          cfg.dataDir
          "--guest"
          "${package}/guest"
          "--cloud-hypervisor"
          "${package}/bin/cloud-hypervisor"
        ];
        User = "root";
        Restart = "on-failure";
        RestartSec = 5;
        Slice = "holy\\x2dci\\x2dagent.slice";
      };
    };
  };
}
