# services.holy-ci: a node, a coordinator or both, from a HolyCI release's prebuilt binaries
# (ADR 0029, architecture.md section 8). Secrets are only ever paths to files (SEC-3), so sops,
# agenix or Bitwarden can put them there; nothing here reads one.
{
  config,
  lib,
  options,
  pkgs,
  ...
}:

let
  inherit (lib) mkOption types;
  cfg = config.services.holy-ci;
  derived = import ./derived.nix { inherit config lib options; };

  # The release this copy of the module came with, written by the release's packing (#607).
  release = if builtins.pathExists ./release.json then lib.importJSON ./release.json else null;

  # A string, not a Nix path: a path literal would copy the secret into the store.
  secretPath =
    description:
    mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "/run/secrets/holy-ci";
      description = description + " An absolute path outside the Nix store, never the secret itself.";
    };

  secrets = {
    "services.holy-ci.releasesTokenFile" = cfg.releasesTokenFile;
    "services.holy-ci.node.joinTokenFile" = cfg.node.joinTokenFile;
    "services.holy-ci.coordinator.appKeyFile" = cfg.coordinator.appKeyFile;
  };

  github = {
    "services.holy-ci.coordinator.github.org" = cfg.coordinator.github.org;
    "services.holy-ci.coordinator.github.appId" = cfg.coordinator.github.appId;
    "services.holy-ci.coordinator.github.installationId" = cfg.coordinator.github.installationId;
    "services.holy-ci.coordinator.appKeyFile" = cfg.coordinator.appKeyFile;
  };
  githubMissing = lib.attrNames (lib.filterAttrs (_: v: v == null) github);

  bothWays = [
    {
      set =
        derived.sliceSetHere
        && derived.has [
          "systemd"
          "slice"
        ];
      message = "services.holy-ci.slice and services.holy-ci.node.settings.systemd.slice are both set: set one.";
    }
    {
      set = cfg.node.joinTokenFile != null && derived.has [ "token_file" ];
      message = "services.holy-ci.node.joinTokenFile and services.holy-ci.node.settings.token_file are both set: set one.";
    }
    {
      set = derived.has [ "state_dir" ];
      message = "services.holy-ci.node.settings.state_dir can't be set: the module gives the node --data-dir, which beats it, so set services.holy-ci.dataDir instead.";
    }
  ];
in
{
  imports = [
    ./node.nix
    ./coordinator.nix
    ./firewall.nix
  ];

  options.services.holy-ci = {
    enable = mkOption {
      type = types.bool;
      default = cfg.node.enable || cfg.coordinator.enable;
      defaultText = lib.literalExpression "node.enable || coordinator.enable";
      description = "Whether to run HolyCI. On when either role is.";
    };

    package = mkOption {
      type = types.nullOr types.package;
      default = null;
      example = lib.literalExpression ''pkgs.callPackage "''${holy-ci}/package.nix" { src = ./holy-ci-0.4.0-linux-amd64.tar.gz; }'';
      description = ''
        The HolyCI release to run. null fetches the release this module came with, using
        releasesTokenFile. Set it to run a release tarball you downloaded yourself.
      '';
    };

    finalPackage = mkOption {
      type = types.nullOr types.package;
      internal = true;
      readOnly = true;
      default =
        if cfg.package != null then
          cfg.package
        else if release != null && cfg.releasesTokenFile != null then
          pkgs.callPackage ./package.nix {
            src = pkgs.callPackage ./fetch-release.nix {
              inherit (release) version assetUrl sha256;
              tokenFile = cfg.releasesTokenFile;
            };
            inherit (release) version;
          }
        else
          null;
      description = "The package the units run.";
    };

    releasesTokenFile = secretPath ''
      A file holding a GitHub token with Contents: read on holy-moly-lab/holy-ci-releases only,
      used to download the release when the system builds. Every build on this host can read it
      (it is added to nix.settings.extra-sandbox-paths), so give it no other access, and let the
      build users read it. Before the first build on a new host, add it to extra-sandbox-paths by
      hand.
    '';

    dataDir = mkOption {
      type = types.str;
      default = "/var/lib/holy-ci";
      description = "Where both roles keep their keys, certificates, runs and images.";
    };

    slice = mkOption {
      type = types.str;
      default = "holy\\x2dci.slice";
      description = ''
        The systemd slice the node's VMs run in, written as node.yaml's systemd.slice. The node
        sets its limits, so name a slice HolyCI doesn't share.
      '';
    };

    openFirewall = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Whether to open the coordinator's node port and dashboard port on firewall.interfaces,
        and on no other interface.
      '';
    };

    firewall.interfaces = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "tailscale0" ];
      description = "The interfaces openFirewall opens the ports on.";
    };

    node = {
      enable = lib.mkEnableOption "the HolyCI node agent, which runs jobs in VMs";

      settings = mkOption {
        type = (pkgs.formats.yaml { }).type;
        default = { };
        example = lib.literalExpression ''
          {
            fleet.coordinators = [ "https://ci.example.ts.net:7443" ];
            fleet.ca_fingerprint = "sha256:…";
            limits.vms = 4;
          }
        '';
        description = ''
          The node's settings, written to /etc/holy-ci/node.yaml and checked with
          `holy-ci config check --node` when the system builds. A change restarts the node.
        '';
      };

      joinTokenFile = secretPath ''
        A file holding a join token from `holy-ci token create`, written as node.yaml's
        token_file. Not needed when the coordinator's settings list this node's key, or when the
        coordinator runs on this host.
      '';
    };

    coordinator = {
      enable = lib.mkEnableOption "the HolyCI coordinator, which serves the dashboard and the node port";

      settings = mkOption {
        type = (pkgs.formats.yaml { }).type;
        default = { };
        example = lib.literalExpression ''
          {
            nodes = [ { name = "wonka-2"; key = "sha256:…"; } ];
            images = [ { name = "ours"; dockerfile = ./ours.Dockerfile; } ];
          }
        '';
        description = ''
          The fleet's settings, written to /etc/holy-ci/holy-ci.yaml and checked with
          `holy-ci config check` when the system builds. A change applies without a restart. An
          image's dockerfile must be a Nix path, such as ./ours.Dockerfile: the build-time check can't read
          a file outside the store. It is installed beside holy-ci.yaml.
        '';
      };

      appKeyFile = secretPath "The GitHub App's private key, given as --github-app-key-file.";

      github = {
        org = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "The GitHub organization whose jobs this fleet runs.";
        };
        appId = mkOption {
          type = types.nullOr (types.either types.str types.ints.positive);
          default = null;
          description = "The GitHub App's id.";
        };
        installationId = mkOption {
          type = types.nullOr (types.either types.str types.ints.positive);
          default = null;
          description = "The GitHub App installation's id.";
        };
      };

      listen = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "100.64.0.1:7080";
        description = ''
          The dashboard's IP:PORT. null serves port 7080 on every loopback and private address,
          never a public one.
        '';
      };

      nodeListen = mkOption {
        type = types.str;
        default = ":7443";
        description = "The node port's address, which nodes dial.";
      };

      nodeAddresses = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "ci.example.ts.net" ];
        description = "More names and addresses nodes dial, added to the node port's certificate.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = pkgs.stdenv.hostPlatform.system == "x86_64-linux";
        message = "services.holy-ci runs on x86_64-linux only, the one system a HolyCI release is built for, not ${pkgs.stdenv.hostPlatform.system}.";
      }
      {
        assertion = cfg.finalPackage != null;
        message =
          if release == null then
            "services.holy-ci.package isn't set, and this copy of the module names no release to fetch: set it to a HolyCI release's package."
          else
            "services.holy-ci.releasesTokenFile isn't set: set it to fetch HolyCI ${release.version}, or set services.holy-ci.package to a release you downloaded.";
      }
      {
        assertion = githubMissing == [ ] || lib.length githubMissing == lib.length (lib.attrNames github);
        message = "services.holy-ci.coordinator: the GitHub settings go together, all four or none; missing ${lib.concatStringsSep ", " githubMissing}.";
      }
      {
        assertion =
          !cfg.node.enable
          || cfg.coordinator.enable
          || derived.has [
            "fleet"
            "coordinators"
          ];
        message = "services.holy-ci.node.settings.fleet.coordinators isn't set: a node with no coordinator on this host needs the coordinator's node port, such as [ \"https://ci.example.ts.net:7443\" ].";
      }
      {
        assertion = !cfg.openFirewall || cfg.firewall.interfaces != [ ];
        message = "services.holy-ci.openFirewall opens ports only on named interfaces: set services.holy-ci.firewall.interfaces, such as [ \"tailscale0\" ].";
      }
    ]
    ++ lib.mapAttrsToList (name: path: {
      assertion = path == null || (lib.hasPrefix "/" path && !lib.hasPrefix builtins.storeDir path);
      message = "${name} must be an absolute path outside the Nix store, where a secret would be readable by every user; not ${path}.";
    }) secrets
    ++ map (b: {
      assertion = !b.set;
      inherit (b) message;
    }) bothWays;

    warnings =
      lib.optional (cfg.openFirewall && !cfg.coordinator.enable)
        "services.holy-ci.openFirewall opens nothing on a host without the coordinator: a node only dials out.";

    environment.systemPackages = lib.optional (cfg.finalPackage != null) cfg.finalPackage;

    nix.settings.extra-sandbox-paths = lib.optional (
      cfg.package == null && cfg.releasesTokenFile != null
    ) "${cfg.releasesTokenFile}?";
  };
}
