# The NixOS firewall's part. The VM-isolation table stays the agent's, which it keeps at runtime
# and restores after a firewall reload (platform.md section 8): two owners of one table would
# fight. IPv4 forwarding is the agent's too.
{
  config,
  lib,
  options,
  ...
}:

let
  cfg = config.services.holy-ci;
  derived = import ./derived.nix { inherit config lib options; };
in
{
  config = lib.mkMerge [
    # The coordinator's ports, only on the interfaces named: never in the global list.
    (lib.mkIf (cfg.enable && cfg.coordinator.enable && cfg.openFirewall) {
      networking.firewall.interfaces = lib.genAttrs cfg.firewall.interfaces (_: {
        allowedTCPPorts = [
          derived.nodePort
          derived.dashboardPort
        ];
      });
    })

    # A VM reaches the node's resolver and package cache through the input hook, where the NixOS
    # firewall would drop it, and a drop in any nftables table is final. Accepting the taps here
    # opens nothing more: the agent's own table runs first and drops all from a tap but those two.
    (lib.mkIf (cfg.enable && cfg.node.enable) {
      networking.firewall.extraInputRules = lib.mkIf config.networking.nftables.enable ''iifname "hc-*" accept'';
      # iptables' wildcard is +.
      networking.firewall.trustedInterfaces = lib.mkIf (!config.networking.nftables.enable) [ "hc-+" ];
    })
  ];
}
