{
  description = "bliss: a proxy client driving xray-core, with NixOS and Home Manager modules";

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

      blissPackage =
        {
          lib,
          rustPlatform,
          pkg-config,
          wrapGAppsHook3,
          copyDesktopItems,
          makeDesktopItem,
          gtk3,
          webkitgtk_4_1,
          libsoup_3,
          openssl,
          glib-networking,
          librsvg,
          xdotool,
          libayatana-appindicator,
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

          nativeBuildInputs = [
            pkg-config
            wrapGAppsHook3
            copyDesktopItems
          ];

          buildInputs = [
            gtk3
            webkitgtk_4_1
            libsoup_3
            openssl
            glib-networking
            librsvg
            xdotool
          ];

          cargoBuildFlags = [
            "--package"
            "bliss"
          ];

          doCheck = false;

          desktopItems = [
            (makeDesktopItem {
              name = "bliss";
              desktopName = "bliss";
              comment = "Proxy client: VLESS, VMess, Trojan, Shadowsocks, Hysteria 2, WireGuard";
              exec = "bliss";
              icon = "bliss";
              terminal = false;
              startupWMClass = "bliss";
              categories = [
                "Network"
                "Security"
              ];
              keywords = [
                "proxy"
                "vpn"
                "xray"
                "vless"
                "shadowsocks"
              ];
            })
          ];

          postInstall = ''
            install -Dm644 crates/app/assets/bliss-mark.png \
              $out/share/icons/hicolor/96x96/apps/bliss.png
          '';

          preFixup = ''
            gappsWrapperArgs+=(
              --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ libayatana-appindicator ]}
            )
          '';

          meta = {
            description = "Proxy client for VLESS, VMess, Trojan, Shadowsocks, SOCKS, Hysteria 2 and WireGuard, built on xray-core";
            homepage = "https://github.com/Maestix/bliss";
            license = lib.licenses.gpl3Plus;
            mainProgram = "bliss";
            platforms = lib.platforms.linux;
          };
        };

      blissModule =
        flavour:
        {
          config,
          lib,
          pkgs,
          ...
        }:
        let
          cfg = config.programs.bliss;
          toml = pkgs.formats.toml { };
          profile = toml.generate "bliss.toml" cfg.settings;
          writes = cfg.settings != { };

          enginePath =
            if flavour == "nixos" then
              "/run/current-system/sw/bin/xray"
            else
              "${config.home.profileDirectory}/bin/xray";

          seed = pkgs.writeShellScript "bliss-seed-profile" ''
            PATH=${lib.makeBinPath [ pkgs.coreutils ]}:$PATH
            target="''${BLISS_PROFILE:-''${XDG_CONFIG_HOME:-$HOME/.config}/bliss/bliss.toml}"
            if [ ! -e "$target" ]; then
              mkdir -p "$(dirname "$target")"
              install -m600 ${profile} "$target"
            fi
          '';

          wrapped = pkgs.symlinkJoin {
            name = "bliss-${cfg.package.version}";
            paths = [ cfg.package ];
            nativeBuildInputs = [ pkgs.makeWrapper ];
            postBuild =
              if cfg.mutableProfile then
                ''
                  wrapProgram $out/bin/bliss --run "${seed} || true"
                ''
              else
                ''
                  wrapProgram $out/bin/bliss --set-default BLISS_PROFILE ${profile}
                '';
          };

          program = if flavour == "nixos" && writes then wrapped else cfg.package;
        in
        {
          options.programs.bliss =
            {
              enable = lib.mkEnableOption "bliss, a proxy client driving xray-core";

              package = lib.mkOption {
                type = lib.types.package;
                default = self.packages.${pkgs.stdenv.hostPlatform.system}.bliss;
                defaultText = lib.literalExpression "bliss.packages.\${system}.bliss";
                description = "The bliss package to install.";
              };

              xray = lib.mkOption {
                type = lib.types.nullOr lib.types.package;
                default = pkgs.xray;
                defaultText = lib.literalExpression "pkgs.xray";
                description = ''
                  The engine bliss drives. It is installed beside bliss and becomes the
                  default of `settings.engine.xray`. Null leaves the engine to bliss,
                  which downloads one into its own data directory.
                '';
              };

              mutableProfile = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = ''
                  Write `settings` once, as a file bliss owns from then on: every change
                  made in its window is kept, and later changes to `settings` reach only
                  a machine whose profile is not there yet. False makes the profile a
                  read-only store path instead, so nothing but Nix can change it —
                  including bliss, which keeps its servers in the same file.
                '';
              };

              settings = lib.mkOption {
                type = toml.type;
                default = { };
                example = lib.literalExpression ''
                  {
                    inbound = {
                      socks = 10808;
                      http = 10809;
                      system_proxy = "set";
                    };
                    tun.enabled = true;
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
                description = ''
                  The profile, written to `bliss.toml` as it stands: every key is the
                  file's own, and `bliss.example.toml` in the repository lists them with
                  their defaults.
                '';
              };
            }
            // lib.optionalAttrs (flavour == "nixos") {
              tun = lib.mkOption {
                type = lib.types.bool;
                default = cfg.settings.tun.enabled or false;
                defaultText = lib.literalExpression "config.programs.bliss.settings.tun.enabled";
                description = ''
                  Give bliss `cap_net_admin` through `/run/wrappers/bin/bliss`, which TUN
                  mode needs to create the adapter and write its routes.
                '';
              };
            };

          config = lib.mkIf cfg.enable (
            lib.mkMerge [
              {
                programs.bliss.settings = lib.mkIf (cfg.xray != null) {
                  engine.xray = lib.mkDefault enginePath;
                };
              }

              (lib.optionalAttrs (flavour == "nixos") (
                lib.mkMerge [
                  {
                    environment.systemPackages = [ program ] ++ lib.optional (cfg.xray != null) cfg.xray;
                  }

                  (lib.mkIf cfg.tun {
                    boot.kernelModules = [ "tun" ];

                    security.wrappers.bliss = {
                      owner = "root";
                      group = "root";
                      capabilities = "cap_net_admin+ep";
                      source = "${program}/bin/bliss";
                    };
                  })
                ]
              ))

              (lib.optionalAttrs (flavour == "home") (
                lib.mkMerge [
                  {
                    home.packages = [ program ] ++ lib.optional (cfg.xray != null) cfg.xray;
                  }

                  (lib.mkIf (writes && !cfg.mutableProfile) {
                    xdg.configFile."bliss/bliss.toml".source = profile;
                  })

                  (lib.mkIf (writes && cfg.mutableProfile) {
                    home.activation.blissProfile = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                      target="${config.xdg.configHome}/bliss/bliss.toml"
                      if [ ! -e "$target" ]; then
                        run mkdir -p "$(dirname "$target")"
                        run install -m600 ${profile} "$target"
                      fi
                    '';
                  })
                ]
              ))
            ]
          );
        };
    in
    {
      packages = forAllSystems (pkgs: rec {
        bliss = pkgs.callPackage blissPackage { };
        default = bliss;
      });

      apps = forAllSystems (
        pkgs:
        let
          bliss = {
            type = "app";
            program = lib.getExe self.packages.${pkgs.stdenv.hostPlatform.system}.bliss;
          };
        in
        {
          inherit bliss;
          default = bliss;
        }
      );

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          inputsFrom = [ self.packages.${pkgs.stdenv.hostPlatform.system}.bliss ];
          packages = [
            pkgs.cargo
            pkgs.rustc
            pkgs.clippy
            pkgs.rustfmt
            pkgs.rust-analyzer
            pkgs.xray
          ];
        };
      });

      formatter = forAllSystems (pkgs: pkgs.nixfmt);

      overlays.default = final: _prev: {
        bliss = final.callPackage blissPackage { };
      };

      nixosModules = rec {
        bliss = blissModule "nixos";
        default = bliss;
      };

      homeModules = rec {
        bliss = blissModule "home";
        default = bliss;
      };

      homeManagerModules = self.homeModules;
    };
}
