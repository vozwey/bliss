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

      blissCommon =
        {
          lib,
          makeDesktopItem,
          libayatana-appindicator,
        }:
        {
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
            install -Dm644 ${./crates/app/assets/bliss-mark.png} \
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

      blissBin =
        {
          lib,
          stdenv,
          fetchurl,
          autoPatchelfHook,
          wrapGAppsHook3,
          copyDesktopItems,
          makeDesktopItem,
          gtk3,
          webkitgtk_4_1,
          libsoup_3,
          openssl,
          glib-networking,
          librsvg,
          libayatana-appindicator,
        }:
        let
          common = blissCommon { inherit lib makeDesktopItem libayatana-appindicator; };
        in
        stdenv.mkDerivation (
          finalAttrs:
          common
          // {
            pname = "bliss-bin";
            version = "0.5.24";

            src = fetchurl {
              url = "https://github.com/Maestix/bliss/releases/download/v${finalAttrs.version}/bliss-v${finalAttrs.version}-linux-x86_64.tar.gz";
              hash = "sha256-dpb11GnQanBdGSiY8oEenzafuc4W3+kHAMqYXS8IrfA=";
            };

            sourceRoot = ".";

            nativeBuildInputs = [
              autoPatchelfHook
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
              (lib.getLib stdenv.cc.cc)
            ];

            dontBuild = true;

            installPhase = ''
              runHook preInstall

              install -Dm755 bliss $out/bin/bliss

              runHook postInstall
            '';

            meta = common.meta // {
              platforms = [ "x86_64-linux" ];
              sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
            };
          }
        );

      blissSrc =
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
        rustPlatform.buildRustPackage (
          blissCommon { inherit lib makeDesktopItem libayatana-appindicator; }
          // {
            pname = "bliss-src";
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
          }
        );

      blissModule =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        with pkgs;
        let
          cfg = config.services.bliss;
          toml = formats.toml { };
          profile = toml.generate "bliss.toml" cfg.settings;
          writes = cfg.settings != { };
        in
        {
          options.services.bliss = {
            enable = lib.mkEnableOption "bliss";

            package = lib.mkOption {
              type = lib.types.package;
              default = self.packages.${stdenv.hostPlatform.system}.bliss-bin;
              defaultText = lib.literalExpression "bliss.packages.\${system}.bliss-bin";
              description = "The bliss package to install.";
            };

            xray = lib.mkOption {
              type = lib.types.nullOr lib.types.package;
              default = xray;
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

                services.bliss.settings = lib.mkIf (cfg.xray != null) {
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
      packages = forAllSystems (
        pkgs:
        with pkgs;
        rec {
          bliss-bin = callPackage blissBin { };
          bliss-src = callPackage blissSrc { };
          default = bliss-bin;
        }
      );

      apps = forAllSystems (
        pkgs:
        with pkgs;
        let
          built = self.packages.${stdenv.hostPlatform.system};
          app = package: {
            type = "app";
            program = lib.getExe package;
          };
        in
        rec {
          bliss-bin = app built.bliss-bin;
          bliss-src = app built.bliss-src;
          default = bliss-bin;
        }
      );

      devShells = forAllSystems (
        pkgs:
        with pkgs;
        {
          default = mkShell {
            inputsFrom = [ self.packages.${stdenv.hostPlatform.system}.bliss-src ];
            packages = [
              cargo
              rustc
              clippy
              rustfmt
              rust-analyzer
              xray
            ];
          };
        }
      );

      formatter = forAllSystems (pkgs: with pkgs; nixfmt);

      overlays.default = final: _prev: {
        bliss-bin = final.callPackage blissBin { };
        bliss-src = final.callPackage blissSrc { };
      };

      homeModules = rec {
        bliss = blissModule;
        default = bliss;
      };

      homeManagerModules = self.homeModules;
    };
}
