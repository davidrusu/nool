{
  description = "hashweb_ui: Nool, the collaborative notes app over HashWeb, for Logos Basecamp (logos-core-nim): QML view + Qt-free C++20 hashweb_ui_backend over hashweb_module";

  inputs = {
    # In step with module-builder's logos-core-nim branch (and the ported reference apps).
    logos-sdk-common.url = "github:logos-co/logos-sdk-common/e701e580de3b497ed4d1d22a11bc7292c000124c";
    logos-sdk-cpp = {
      url = "github:logos-co/logos-sdk-cpp/25e33c3eb0cb4cb97b3d798373dee7a791fa68ff";
      inputs.logos-sdk-common.follows = "logos-sdk-common";
    };
    logos-core-nim = {
      url = "github:logos-co/logos-core-nim/d8f754ccd553f42e6cd0d87668da932daf3e7cbb";
      inputs.logos-sdk-common.follows = "logos-sdk-common";
    };
    logos-view-module = {
      url = "github:logos-co/logos-view-module/logos-core-nim";
      flake = false;
    };
    logos-view-module-runtime = {
      url = "github:logos-co/logos-view-module-runtime/logos-core-nim";
      flake = false;
    };
    logos-module-builder = {
      url = "github:logos-co/logos-module-builder/logos-core-nim";
      inputs.logos-sdk-cpp.follows = "logos-sdk-cpp";
      inputs.logos-sdk-common.follows = "logos-sdk-common";
      inputs.logos-core-nim.follows = "logos-core-nim";
      inputs.logos-view-module-v2.follows = "logos-view-module";
      inputs.logos-view-module-runtime-v2.follows = "logos-view-module-runtime";
    };
    nixpkgs.follows = "logos-sdk-cpp/nixpkgs";
  };

  outputs =
    {
      self,
      nixpkgs,
      logos-sdk-common,
      logos-sdk-cpp,
      logos-view-module,
      logos-module-builder,
      ...
    }:
    let
      inherit (nixpkgs) lib;
      systems = [
        "aarch64-darwin"
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: lib.genAttrs systems f;
      version = "0.2.0";

      perSystem =
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          lcnCommon = logos-sdk-common.packages.${system}.lcn-common;
          logosSdkCpp = logos-sdk-cpp.packages.${system}.logos-sdk-cpp;
          mkLogosUiLgxPackage = logos-module-builder.lib.mkLogosUiLgxPackageFor system;
          graphvizStatic = pkgs.callPackage ./nix/graphviz-static.nix { };
          lcnUiModelCddl = "${logos-view-module}/contracts/lcn_ui_model.cddl";

          # The consumer side of hashweb_module: its types and client, rendered from the vendored
          # contract (contracts/external/, a byte copy of the module's own).
          # Plus the hub's deterministic `logos.schema_response` CBOR, which `open_route` presents.
          hubClient = pkgs.runCommand "hashweb-ui-hub-client"
            {
              nativeBuildInputs = [
                lcnCommon
                logosSdkCpp
                pkgs.python3
              ];
            }
            ''
              mkdir -p $out
              lcn-common describe --out:$out ${./contracts/external/hashweb_module.cddl}
              logos-cpp-gen render $out/hashweb_module.lcnbd --out:$out
              logos-cpp-gen client $out/hashweb_module.lcnbd --out:$out
              python3 ${./tools/embed_schema_cbor.py} \
                ${./contracts/external/hashweb_module.cddl} \
                $out/hashweb_module_schema.hpp \
                --namespace hashweb_ui_schemas \
                --symbol kHashwebModuleSchemaCbor \
                --guard HASHWEB_UI_HASHWEB_MODULE_SCHEMA_HPP
              test -s $out/hashweb_module_client.hpp
              test -s $out/hashweb_module_schema.hpp
            '';

          lgx = mkLogosUiLgxPackage {
            packageName = "hashweb-ui";
            inherit version;
            src = ./.;
            moduleName = "hashweb_ui_backend";
            contractFile = ./contracts/hashweb_ui_backend.cddl;
            supportFiles = [ lcnUiModelCddl ];
            qmlDir = ./src/qml;
            iconsDir = ./src/icons;
            appMeta = {
              display_name = "Nool";
              description = "Notes you write together, peer to peer and offline-first";
              category = "documents";
              main_qml = "HashwebView.qml";
              icon = "nool.png";
              backend_module = "hashweb_ui_backend";
              intent_actions = [ ];
              min_basecamp_version = "2.0.0";
            };
            cmakeFlags = [ "-DLOGOS_CLIENTS_DIR=${hubClient}" "-DGRAPHVIZ_STATIC_DIR=${graphvizStatic}" ];
            devSign = true;
            runConform = true;
          };
        in
        {
          packages = {
            default = lgx;
            hashweb-ui = lgx;
            inherit hubClient graphvizStatic;
            generated = lgx.generated;
          };
          checks = {
            lcn-conform = lgx.backendModule.conformCheck;
          };
        };

      bySystem = forAllSystems perSystem;
    in
    {
      packages = forAllSystems (s: bySystem.${s}.packages);
      checks = forAllSystems (s: bySystem.${s}.checks);
    };
}
