{
  description = "Nool for Basecamp 0.4.x: the logos-core-nim modules, hosted by nool-host inside a 0.4.x universal UI module";

  inputs = {
    # Basecamp 0.4.2's pin of the builder (its flake.lock), so the plugin matches that release.
    logos-module-builder.url = "github:logos-co/logos-module-builder/c1572d8fab858151e2547c752a856dc96215c290";
    # The delivery_module Basecamp 0.4.2's catalogue ships (Logos-signed; installed as a dependency).
    delivery_module.url = "github:logos-co/logos-delivery-module/v0.4.2";
    # Likewise storage_module (full-size pictures): the version Basecamp 0.4.2 bundles.
    storage_module.url = "github:logos-co/logos-storage-module/v3.1.1";
    # And blockchain_module, for its contract only: Nool runs without it, and does not bundle it.
    blockchain_module.url = "github:logos-blockchain/logos-blockchain-module/0.4.3";

    # Nool itself: the view (src/qml, src/icons) and the logos-core-nim nool_backend, from
    # this same repository (always the commit being built).
    nool.url = "path:..";
    # The hub (nool_module), logos-core-nim build. For the dev loop, build with
    # `--override-input hub "git+file://$HOME/src/hashseq?dir=basecamp"`. Not `path:`: that copies
    # the whole directory, rust-lib/target included, into the store on every build. git+file
    # takes tracked files only (uncommitted edits included; `git add` new files).
    hub.url = "github:davidrusu/nool-module";
    # The library the hub reads and keeps editor lists on the chain with (hashseq, basecamp/chain).
    # Dev loop: `--override-input chain "git+file://$HOME/src/hashseq?dir=basecamp/chain"`.
    chain.url = "github:davidrusu/nool-module?dir=chain";

    # nool-host is Rust 2024; the builder's nixpkgs may predate it.
    nixpkgs-rust.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  };

  outputs =
    inputs@{
      logos-module-builder,
      nool,
      hub,
      chain,
      nixpkgs-rust,
      ...
    }:
    let
      systems = [ "aarch64-darwin" "x86_64-linux" "aarch64-linux" ];
      pkgsFor = system: import logos-module-builder.inputs.nixpkgs { inherit system; };

      noolHostFor =
        system:
        let
          rpkgs = import nixpkgs-rust { inherit system; };
        in
        rpkgs.rustPlatform.buildRustPackage {
          pname = "nool-host";
          version = "0.1.0";
          src = ./host;
          cargoLock = {
            lockFile = ./host/Cargo.lock;
            allowBuiltinFetchGit = true;
          };
          doCheck = false;
          installPhase = ''
            runHook preInstall
            mkdir -p $out/lib $out/include
            find target -path '*/release/libnool_host.a' -exec cp {} $out/lib/ \; -quit
            test -s $out/lib/libnool_host.a
            cp include/nool_host.h $out/include/
            runHook postInstall
          '';
        };

      # The module's source: bc04's own files, plus the shared view.
      moduleSrcFor =
        system:
        (pkgsFor system).runCommand "nool-bc04-src" { } ''
          cp -R --no-preserve=mode,ownership ${./.} $out
          rm -rf $out/host $out/flake.nix $out/flake.lock
          mkdir -p $out/src/qml $out/src/icons
          cp -R --no-preserve=mode,ownership ${nool}/src/qml/. $out/src/qml/
          cp -R --no-preserve=mode,ownership ${nool}/src/icons/. $out/src/icons/
          python3=${(pkgsFor system).python3}/bin/python3
          $python3 ${./tools/gen_rep.py} ${nool}/contracts/nool_backend.cddl $out/src --check
        '';

      moduleFor =
        system:
        let
          pkgs = pkgsFor system;
          noolHost = noolHostFor system;
          hubLib = hub.packages.${system}.default;
          uiLib = nool.packages.${system}.default;
          chainLib = chain.packages.${system}.default;
          ext = pkgs.stdenv.hostPlatform.extensions.sharedLibrary;
        in
        logos-module-builder.lib.mkLogosQmlModule {
          src = moduleSrcFor system;
          configFile = ./metadata.json;
          flakeInputs = inputs;
          extraNativeBuildInputs = pkgs.lib.optionals pkgs.stdenv.isDarwin [
            pkgs.darwin.sigtool
            pkgs.darwin.cctools
          ];
          preConfigure = ''
            export NOOL_HOST_DIR=${noolHost}
          '';
          # Nool's two logos-core-nim modules, beside the plugin; nool-host dlopens them as
          # nool_lcn_{hub,ui}${ext} (nool_backend.cpp, NOOL_LIB_SUFFIX), and the hub nool_lcn_chain.
          postInstall = ''
            # The backend's lib output only (the builder runs this hook for its other outputs too).
            if [ -n "$(find $out/lib -maxdepth 1 -name '*_plugin${ext}' 2>/dev/null)" ]; then
            # The plugin links with undefined symbols allowed, so a missing definition of
            # ours only shows up at dlopen. Catch it here.
            undef=$(nm -u $out/lib/*_plugin${ext} | c++filt | grep -E 'NoolBackend|nool::' || true)
            if [ -n "$undef" ]; then
              echo "undefined symbols of our own in the plugin:"; echo "$undef"; exit 1
            fi
            install -m 0644 ${hubLib}/lib/libnool_module${ext} $out/lib/nool_lcn_hub${ext}
            install -m 0644 ${uiLib}/lib/libnool_backend${ext} $out/lib/nool_lcn_ui${ext}
            install -m 0644 ${chainLib}/lib/libnool_chain${ext} $out/lib/nool_lcn_chain${ext}
          ''
          + (
            if pkgs.stdenv.isDarwin then
              # They may name nothing from the Nix store (a portable package has no store).
              ''
                for f in $out/lib/nool_lcn_{hub,ui,chain}.dylib; do
                  chmod u+w "$f"
                  install_name_tool -id "@rpath/$(basename "$f")" "$f"
                  for dep in $(otool -L "$f" | tail -n +2 | awk '{print $1}' | grep '^/nix/store/' || true); do
                    case "$dep" in
                      */libiconv.2.dylib) install_name_tool -change "$dep" /usr/lib/libiconv.2.dylib "$f" ;;
                      */libc++.1.dylib) install_name_tool -change "$dep" /usr/lib/libc++.1.dylib "$f" ;;
                      *) echo "nool: $f links $dep, which a portable package cannot carry" >&2; exit 1 ;;
                    esac
                  done
                  codesign -f -s - "$f"
                done
              ''
            else
              # On Linux the lgx bundler (nix-bundle-dir) rewrites every payload library's
              # rpath and copies in what it needs, as it does for the plugin.
              ''
                for f in $out/lib/nool_lcn_{hub,ui,chain}.so; do
                  chmod u+w "$f"
                  patchelf --set-soname "$(basename "$f")" "$f"
                done
              ''
          )
          + ''
            fi
          '';
        };
    in
    {
      packages = builtins.listToAttrs (
        map (system: {
          name = system;
          value =
            let
              m = moduleFor system;
            in
            # Names spelled out, values lazy: `src` is a derivation the builder reads at
            # evaluation time, so forcing `m` builds it. The catalog CI asks which systems
            # expose `lgx-portable` from a Linux runner; listing the names here answers that
            # without building a darwin derivation there.
            builtins.listToAttrs (
              map (n: { name = n; value = m.packages.${system}.${n}; }) [
                "default" "generate" "install" "install-portable" "lgx" "lgx-portable"
                "lib" "nool-generate" "nool-lib" "ui-dev" "ui-dev-portable"
              ]
            )
            // {
              nool-host = noolHostFor system;
              src = moduleSrcFor system;
            };
        }) systems
      );
    };
}
