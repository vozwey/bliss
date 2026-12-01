{
  description = "bliss: a proxy client driving xray-core, with a Home Manager module";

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
        in
        {
          options.programs.bliss = {
            enable = lib.mkEnableOption "bliss";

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
              description = "The engine to install and point the profile at, or null to let bliss fetch one.";
            };

            mutableProfile = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Write the profile once and leave it to bliss, instead of linking it read-only.";
            };

            settings = lib.mkOption {
              type = toml.type;
              default = { };
              description = "The profile, written to bliss.toml with the keys of bliss.example.toml.";
            };
          };

          config = lib.mkIf cfg.enable (
            lib.mkMerge [
              {
                home.packages = [ cfg.package ] ++ lib.optional (cfg.xray != null) cfg.xray;

                programs.bliss.settings = lib.mkIf (cfg.xray != null) {
                  engine.xray = lib.mkDefault "${config.home.profileDirectory}/bin/xray";
                };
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

      homeModules = rec {
        bliss = blissModule;
        default = bliss;
      };

      homeManagerModules = self.homeModules;
    };
}
