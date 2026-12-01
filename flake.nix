{
  description = "bliss: a proxy client on top of xray-core";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;

      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      forAllSystems = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      header = "# Written by bliss. Change settings in its window: this file is rewritten\n# whole after every change, and nothing added here by hand is kept.\n\n";

      mkPackage =
        pkgs:
        pkgs.callPackage (
          {
            lib,
            rustPlatform,
            pkg-config,
            makeBinaryWrapper,
            wrapGAppsHook3,
            copyDesktopItems,
            makeDesktopItem,
            webkitgtk_4_1,
            gtk3,
            libsoup_3,
            openssl,
            xdotool,
            librsvg,
            glib,
            glib-networking,
            dconf,
            gsettings-desktop-schemas,
            libayatana-appindicator,
            openvpn,
            xdg-utils,
          }:
          rustPlatform.buildRustPackage {
            pname = "bliss";
            version = (lib.importTOML ./Cargo.toml).workspace.package.version;

            src = lib.fileset.toSource {
              root = ./.;
              fileset = lib.fileset.unions [
                ./Cargo.toml
                ./Cargo.lock
                ./crates
              ];
            };

            cargoLock.lockFile = ./Cargo.lock;
            cargoBuildFlags = [
              "--package"
              "bliss"
            ];
            doCheck = false;

            nativeBuildInputs = [
              pkg-config
              makeBinaryWrapper
              wrapGAppsHook3
              copyDesktopItems
            ];

            buildInputs = [
              webkitgtk_4_1
              gtk3
              libsoup_3
              openssl
              xdotool
              librsvg
              glib
              glib-networking
              dconf
              gsettings-desktop-schemas
              libayatana-appindicator
            ];

            dontWrapGApps = true;

            desktopItems = [
              (makeDesktopItem {
                name = "bliss";
                desktopName = "Bliss";
                comment = "Proxy client";
                exec = "bliss";
                icon = "bliss";
                categories = [ "Network" ];
              })
            ];

            postInstall = ''
              mkdir -p $out/libexec/bliss
              mv $out/bin/bliss $out/libexec/bliss/bliss
              install -Dm644 crates/app/assets/bliss-mark.png $out/share/icons/hicolor/96x96/apps/bliss.png
            '';

            preFixup = ''
              makeWrapper $out/libexec/bliss/bliss $out/bin/bliss \
                "''${gappsWrapperArgs[@]}" \
                --set APPIMAGE $out/bin/bliss \
                --prefix PATH : ${
                  lib.makeBinPath [
                    glib
                    openvpn
                    xdg-utils
                  ]
                } \
                --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ libayatana-appindicator ]}
            '';

            meta = {
              description = "Proxy client for VLESS, VMess, Trojan, Shadowsocks, Hysteria 2 and WireGuard";
              homepage = "https://github.com/Maestix/bliss";
              license = lib.licenses.gpl3Plus;
              mainProgram = "bliss";
              platforms = lib.platforms.linux;
            };
          }
        ) { };

      pythonEnv = pkgs: pkgs.python3.withPackages (ps: [ ps.tomli-w ]);

      mergeScript =
        pkgs:
        pkgs.writeText "bliss-merge.py" ''
          import os
          import sys
          import tempfile
          import tomllib

          import tomli_w


          def merge(base, declared):
              merged = dict(base)
              for key, value in declared.items():
                  if isinstance(value, dict) and isinstance(merged.get(key), dict):
                      merged[key] = merge(merged[key], value)
                  else:
                      merged[key] = value
              return merged


          declared_path, target, header = sys.argv[1:4]

          with open(declared_path, "rb") as handle:
              declared = tomllib.load(handle)

          current = {}
          if os.path.lexists(target):
              try:
                  with open(target, "rb") as handle:
                      current = tomllib.load(handle)
              except (OSError, tomllib.TOMLDecodeError):
                  os.replace(target, target + ".bak")

          directory = os.path.dirname(target)
          os.makedirs(directory, exist_ok=True)
          descriptor, staged = tempfile.mkstemp(dir=directory, prefix=".bliss.toml.")
          with os.fdopen(descriptor, "w") as handle:
              handle.write(header + tomli_w.dumps(merge(current, declared)))
          os.replace(staged, target)
        '';

      profileOf =
        cfg:
        lib.recursiveUpdate (lib.optionalAttrs (cfg.xray != null) {
          engine.xray = lib.getExe cfg.xray;
        }) cfg.settings;

      installProfile =
        pkgs: cfg: target:
        lib.escapeShellArgs [
          "${pythonEnv pkgs}/bin/python3"
          (mergeScript pkgs)
          ((pkgs.formats.toml { }).generate "bliss.toml" (profileOf cfg))
          target
          header
        ];

      mkOptions = pkgs: {
        enable = lib.mkEnableOption "bliss";

        package = lib.mkOption {
          type = lib.types.package;
          default = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
          defaultText = lib.literalExpression "bliss from this flake";
          description = "The bliss package to use.";
        };

        xray = lib.mkOption {
          type = lib.types.nullOr lib.types.package;
          default = pkgs.xray;
          defaultText = lib.literalExpression "pkgs.xray";
          description = "The engine bliss drives, written to `settings.engine.xray` unless that is set. With null bliss offers to download its own.";
        };

        settings = lib.mkOption {
          type = (pkgs.formats.toml { }).type;
          default = { };
          example = lib.literalExpression ''
            {
              inbound.socks = 1080;
              inbound.system_proxy = "set";
              routing = {
                fallback = "proxy";
                rule = [
                  {
                    name = "Local network";
                    action = "direct";
                    ip = [ "192.168.0.0/16" ];
                  }
                ];
              };
            }
          '';
          description = "The profile, written as bliss.toml (see bliss.example.toml in the repository for the keys). On every activation the keys set here replace the same keys in the existing profile and everything else in it, servers and subscriptions added in the window included, is kept. The Nix store is world-readable: keep server links and subscription addresses out of it.";
        };
      };
    in
    {
      packages = forAllSystems (pkgs: rec {
        bliss = mkPackage pkgs;
        default = bliss;
      });

      overlays.default = final: _: { bliss = mkPackage final; };

      homeModules.default =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        let
          cfg = config.programs.bliss;
        in
        {
          options.programs.bliss = mkOptions pkgs;

          config = lib.mkIf cfg.enable {
            home.packages = [ cfg.package ];

            home.activation.bliss = lib.mkIf (profileOf cfg != { }) (
              lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                run ${installProfile pkgs cfg "${config.xdg.configHome}/bliss/bliss.toml"}
              ''
            );
          };
        };

      nixosModules.default =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        let
          cfg = config.programs.bliss;
        in
        {
          options.programs.bliss = mkOptions pkgs // {
            users = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              example = [ "alice" ];
              description = "Users whose ~/.config/bliss/bliss.toml is brought in line with `settings` on every activation.";
            };

            tun = lib.mkOption {
              type = lib.types.bool;
              default = cfg.settings.tun.enabled or false;
              defaultText = lib.literalExpression "settings.tun.enabled or false";
              description = "Run bliss through a security wrapper holding CAP_NET_ADMIN, which the TUN adapter needs.";
            };
          };

          config = lib.mkIf cfg.enable {
            environment.systemPackages = [ cfg.package ];

            security.polkit.enable = lib.mkDefault true;

            security.wrappers.bliss = lib.mkIf cfg.tun {
              source = lib.getExe cfg.package;
              capabilities = "cap_net_admin+ep";
              owner = "root";
              group = "root";
            };

            system.activationScripts.bliss = lib.mkIf (cfg.users != [ ] && profileOf cfg != { }) (
              lib.stringAfter [ "users" ] (
                lib.concatMapStringsSep "\n" (name: ''
                  ${pkgs.util-linux}/bin/runuser -u ${lib.escapeShellArg name} -- ${
                    installProfile pkgs cfg "${config.users.users.${name}.home}/.config/bliss/bliss.toml"
                  } || echo "bliss: could not update the profile of ${name}" >&2
                '') cfg.users
              )
            );
          };
        };

      homeManagerModules = self.homeModules;
    };
}
