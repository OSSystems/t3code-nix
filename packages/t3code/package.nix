{
  lib,
  autoPatchelfHook,
  callPackage,
  chromium,
  desktop-file-utils,
  electron_44,
  fetchFromGitHub,
  fetchPnpmDeps,
  makeDesktopItem,
  nodejs_26,
  pnpm_12,
  python3,
  rustPlatform,
  stdenv,
  t3code,
  vulkan-loader,
  xdg-utils,
  zstd,
}:

let
  version = "0.1.18";

  # v0.1.15 pins pnpm 12.26.0. nixpkgs' pnpm 12.9.0 rejects its lockfile: it compares the
  # catalog specifier of an overridden dependency (undici) against the wrong side.
  pnpm =
    (pnpm_12.override {
      version = "12.26.0";
      srcHash = "sha256-2tfLwn9otsByuIEozksOVV9f7jcPhIkVveMd6CfkQdc=";
      cargoHash = "sha256-VIwECY9es+86zTHN6nI+E8AakBn+1aB1+U0jbcV2H88=";
      # The nixpkgs webpki bump is already in this release.
      cargoPatches = [ ];
      # The nixpkgs CVE-2026-145650 backport is already in this release.
      patches = [ ];
    }).overrideAttrs
      (oldAttrs: {
        # 12.26 links its store compression against the system zstd.
        buildInputs = oldAttrs.buildInputs ++ [ zstd ];
      });

  browser = chromium;
  browserProfileName = "t3-nix-${baseNameOf (toString browser.browser)}";

  src = fetchFromGitHub {
    owner = "pingdotgg";
    repo = "t3code";
    tag = "v${version}";
    hash = "sha256-XZCFcfX3hXEYxmWjqo+18tLf/pGuvkUye1K8WXK9L04=";
  };

  patches = [
    ./patches/0001-feat-server-agents-start-with-the-project-s-direnv-e.patch
    ./patches/0002-fix-clients-hide-Allow-.envrc-from-clients-without-t.patch
    ./patches/0003-fix-server-setup-script-terminals-can-unset-variable.patch
    ./patches/0004-fix-acp-registry-agents-resolve-their-binary-on-the-.patch
    ./patches/0005-feat-server-Codex-runs-one-shared-process-per-projec.patch
    ./patches/0006-feat-approve-a-project-s-.envrc-once-and-load-it-aut.patch
    ./patches/0007-feat-server-worktree-setup-scripts-start-with-the-di.patch
    ./patches/0008-feat-web-ask-to-approve-a-project-s-.envrc-and-show-.patch
    ./patches/0009-feat-mobile-ask-to-approve-a-project-s-.envrc-and-ad.patch
    ./patches/0010-feat-muse-Muse-agents-start-with-the-project-s-diren.patch
    ./patches/0011-feat-server-Git-hooks-start-with-the-project-s-diren.patch
    ./patches/0012-feat-choose-the-flake-dev-shell-a-project-s-direnv-e.patch
    ./patches/0013-fix-server-agents-get-the-.envrc-PATH-after-the-serv.patch
    # workbench-nix sets the policy this adds: its VMs grow after an agent starts.
    ./patches/0014-feat-server-the-host-can-manage-the-agents-memory.patch
  ];

  captureHelpers = lib.genAttrs [ "kde" "hyprland" ] (
    backend: callPackage ./capture-helper.nix { inherit backend src version; }
  );

  unwrapped = t3code.unwrapped.overrideAttrs (
    finalAttrs: oldAttrs: {
      inherit version src patches;

      # Backport of https://github.com/NixOS/nixpkgs/pull/582335: the downloaded browser cannot run on
      # NixOS. Keying the AppArmor profile by store path makes setup rerun after browser updates.
      postPatch =
        let
          # v0.1.14 binds the dev server to 127.0.0.1 itself, so this nixpkgs substitution no longer matches.
          nixpkgsPostPatch =
            lib.replaceStrings
              [
                ''
                  substituteInPlace apps/web/vite.config.ts \
                    --replace-fail 'const host = explicitHost || "localhost";' \
                                   'const host = explicitHost || "127.0.0.1";'
                ''
              ]
              [ "" ]
              (oldAttrs.postPatch or "");
        in
        nixpkgsPostPatch
        + ''
          substituteInPlace apps/server/src/preview/PreviewBrowser.ts \
            --replace-fail 'const executable = path.join(installRoot, release.version, executableName);' \
                           'const executable = "${lib.getExe browser}";'

          substituteInPlace apps/server/src/preview/PreviewBrowserHost.ts \
            --replace-fail 't3-chrome-headless-shell' '${browserProfileName}' \
            --replace-fail '/**/tools/chrome-headless-shell/*/*/chrome-headless-shell' \
                           '${browser.browser}/libexec/chromium/chromium'

          substituteInPlace apps/server/src/cli/browser.ts \
            --replace-fail 'const browser = yield* installedBrowser(baseDirPath);' \
                           'const browser = Option.some("${lib.getExe browser}");'

          # Backport of https://github.com/NixOS/nixpkgs/pull/575673: shared Electron runs the app
          # unpackaged, so the backend would otherwise start in the read-only store.
          substituteInPlace apps/desktop/src/app/DesktopEnvironment.ts \
            --replace-fail 'backendCwd: input.isPackaged ? homeDirectory : appRoot,' \
                           'backendCwd: homeDirectory,'
        '';

      # Connect is disabled unless the public production identifiers are embedded at build time.
      preBuild = ''
        cp .env.example .env
      ''
      + (oldAttrs.preBuild or "");

      # Backport of https://github.com/NixOS/nixpkgs/pull/589125: voice input loads speech
      # libraries that need libstdc++ and Vulkan, and window capture needs the GNOME extension
      # and the KDE and Hyprland helpers.
      nativeBuildInputs = lib.remove pnpm_12 oldAttrs.nativeBuildInputs ++ [
        pnpm
        autoPatchelfHook
      ];
      buildInputs = oldAttrs.buildInputs ++ [
        stdenv.cc.cc.lib
        vulkan-loader
      ];
      # The pnpm tree includes static, musl and foreign-platform binaries; patch only host modules.
      dontAutoPatchelf = true;
      # Speech backends load sibling libraries relative to their own directory.
      autoPatchelfFlags = [ "--preserve-origin" ];

      # `server` is the server alone, for hosts without a desktop: the bundled server and the
      # packages it keeps outside the bundle, without the desktop app or Electron.
      outputs = (oldAttrs.outputs or [ "out" ]) ++ [ "server" ];

      # Backport of https://github.com/NixOS/nixpkgs/pull/582628: install only the packages that
      # upstream's release artifacts keep outside the bundles, instead of the whole pnpm tree.
      installPhase =
        let
          workspaceCopy = ''
            cp --recursive --no-preserve=mode node_modules "$out"/libexec/t3code
            cp --recursive --no-preserve=mode apps/server/{node_modules,dist} "$out"/libexec/t3code/apps/server
            cp --recursive --no-preserve=mode \
              apps/desktop/{node_modules,dist-electron} \
              "$out"/libexec/t3code/apps/desktop
          '';
          runtimeCopy = ''
            node --input-type=module > runtime-dependencies.json <<'JS'
            import fs from 'node:fs';
            import { selectCliRuntimeExternalDependencies } from './scripts/lib/cli-external-packages.ts';
            import { selectDesktopRuntimeExternalDependencies } from './scripts/lib/desktop-external-packages.ts';

            const server = JSON.parse(fs.readFileSync('apps/server/package.json', 'utf8'));
            const desktop = JSON.parse(fs.readFileSync('apps/desktop/package.json', 'utf8'));
            console.log(JSON.stringify({
              'apps/server': Object.keys(selectCliRuntimeExternalDependencies(server.dependencies)),
              'apps/desktop': Object.keys(selectDesktopRuntimeExternalDependencies(desktop.dependencies)),
            }));
            JS
            jq '{"apps/server"}' runtime-dependencies.json > server-runtime-dependencies.json

            ${python3.interpreter} ${./stage-runtime.py} . "$out"/libexec/t3code runtime-dependencies.json
            ${python3.interpreter} ${./stage-runtime.py} . "$server"/libexec/t3code server-runtime-dependencies.json
            cp --recursive --no-preserve=mode apps/server/dist "$out"/libexec/t3code/apps/server
            cp --recursive --no-preserve=mode apps/server/dist "$server"/libexec/t3code/apps/server
            cp --recursive --no-preserve=mode apps/desktop/dist-electron "$out"/libexec/t3code/apps/desktop
          '';
        in
        assert lib.hasInfix workspaceCopy oldAttrs.installPhase;
        builtins.replaceStrings [ workspaceCopy ] [ runtimeCopy ] oldAttrs.installPhase;

      # Strip only reads ELF files; trying every JavaScript and metadata file takes minutes.
      stripExclude = [
        "*.js"
        "*.mjs"
        "*.cjs"
        "*.ts"
        "*.mts"
        "*.cts"
        "*.json"
        "*.md"
      ];

      postInstall = (oldAttrs.postInstall or "") + ''
        find "$server/libexec/t3code" -xtype l -delete
        for root in "$out" "$server"; do
          find "$root/libexec/t3code" -name '*.map' -delete
          # onnxruntime-node ships its runtime for every platform.
          find "$root/libexec/t3code/node_modules/.pnpm" -type d \
            -path '*/onnxruntime-node/bin/napi-v6/*/*' ! -path '*/napi-v6/*/*/*' \
            ! -path '*/napi-v6/linux/${stdenv.hostPlatform.node.arch}' -prune -exec rm -r {} +
        done
        makeWrapper ${lib.getExe nodejs_26} "$server/bin/t3" \
          --add-flags "$server/libexec/t3code/apps/server/dist/bin.mjs"
        # The linker adds $out/lib to the wrapper's rpath, which would keep the desktop app.
        patchelf --shrink-rpath "$server/bin/t3"

        # Shared Electron uses the unpackaged resource paths in DesktopSnapShot.
        while IFS= read -r file; do
          install -Dm444 "apps/desktop/gnome-extension/$file" \
            "$out/libexec/t3code/apps/desktop/gnome-extension/$file"
        done < <(jq -r '.files[]' apps/desktop/gnome-extension/bundle.json)

        # The setup code rejects symlinks, including for bundled helpers.
        install -Dm755 ${lib.getExe captureHelpers.kde} \
          "$out/libexec/t3code/native/kde-snap-shot/target/release/t3-kde-snap-shot"
        install -Dm755 ${lib.getExe captureHelpers.hyprland} \
          "$out/libexec/t3code/native/hyprland-snap-shot/target/release/t3-hyprland-snap-shot"
        cp -r ${captureHelpers.hyprland}/share/t3code/hyprland-capture/protocols \
          "$out/libexec/t3code/native/hyprland-snap-shot/"
      '';

      postFixup = ''
        for root in "$out" "$server"; do
          store="$root/libexec/t3code/node_modules/.pnpm"
          autoPatchelf \
            "$store"/node-pty@*/node_modules/node-pty/prebuilds/linux-${stdenv.hostPlatform.node.arch} \
            "$store"/@koromix+koffi-linux-${stdenv.hostPlatform.node.arch}@*/node_modules/@koromix/koffi-linux-${stdenv.hostPlatform.node.arch}/linux_${stdenv.hostPlatform.node.arch} \
            "$store"/@transcribe-cpp+linux-${stdenv.hostPlatform.node.arch}-cpu-vulkan@*/node_modules/@transcribe-cpp/linux-${stdenv.hostPlatform.node.arch}-cpu-vulkan \
            "$store"/onnxruntime-node@*/node_modules/onnxruntime-node/bin/napi-v6/linux/${stdenv.hostPlatform.node.arch}
        done
      '';

      doInstallCheck = stdenv.buildPlatform.canExecute stdenv.hostPlatform;
      installCheckPhase = ''
        runHook preInstallCheck

        # The standalone Node CLI can mask missing C++ runtime dependencies; exercise local
        # dictation with the same runtime as the desktop worker.
        ELECTRON_RUN_AS_NODE=1 ${lib.getExe electron_44} --input-type=module -e '
          const speech = await import(process.argv[1]);
          if (!speech.getAvailableBackends().some(backend => backend.kind === "cpu")) {
            throw new Error("Native speech CPU backend is unavailable");
          }
        ' "$out/libexec/t3code/apps/server/node_modules/transcribe-cpp/dist/index.js"
        # Electron does not load libstdc++, which the dictation cleanup model runtime needs.
        ELECTRON_RUN_AS_NODE=1 ${lib.getExe electron_44} -e 'require(process.argv[1])' \
          "$out/libexec/t3code/apps/server/node_modules/onnxruntime-node"

        HOME=$TMPDIR "$server/bin/t3" --version
        ${lib.getExe nodejs_26} --input-type=module -e '
          const speech = await import(process.argv[1]);
          if (!speech.getAvailableBackends().some(backend => backend.kind === "cpu")) {
            throw new Error("Native speech CPU backend is unavailable to the server");
          }
        ' "$server/libexec/t3code/apps/server/node_modules/transcribe-cpp/dist/index.js"

        runHook postInstallCheck
      '';

      desktopItems = [
        (makeDesktopItem {
          # The app sets this desktop file name, which Wayland compositors and portals use as its app ID.
          name = "com.t3tools.T3Code";
          desktopName = "T3 Code (Beta)";
          comment = "Minimal web GUI for coding agents";
          exec = "t3code-desktop %U";
          terminal = false;
          icon = "t3code";
          startupWMClass = "com.t3tools.T3Code";
          categories = [ "Development" ];
          mimeTypes = [ "x-scheme-handler/t3code" ];
        })
      ];

      pnpmDeps = fetchPnpmDeps {
        inherit pnpm;
        inherit (finalAttrs)
          pname
          version
          src
          patches
          pnpmWorkspaces
          ;
        fetcherVersion = 4;
        hash = "sha256-/oqwhr8w63TnI9BLjlqciOVS65rctqYEwFdzt4gqI84=";
      };

      passthru = (oldAttrs.passthru or { }) // {
        inherit browser captureHelpers;
        tests = (oldAttrs.passthru.tests or { }) // {
          browser = callPackage ./browser-test.nix {
            inherit browser;
            t3code = finalAttrs.finalPackage;
          };
        };
      };
    }
  );

  resourceMonitor = t3code.resourceMonitor.overrideAttrs {
    inherit version src;
    cargoDeps = rustPlatform.fetchCargoVendor {
      inherit src;
      sourceRoot = "${src.name}/native/resource-monitor";
      hash = "sha256-QartZALjE2BxgfKcV3CJjtG6oSNE/Vcbz2ESx1UrRbk=";
    };
  };

  server =
    (t3code.override {
      t3code-unwrapped = unwrapped.server;
      t3code-resource-monitor = resourceMonitor;
    }).overrideAttrs
      (oldAttrs: {
        pname = "t3code-server";
        name = "t3code-server-${version}";
        meta = oldAttrs.meta // {
          mainProgram = "t3";
        };
      });
in
(t3code.override {
  t3code-unwrapped = unwrapped;
  t3code-resource-monitor = resourceMonitor;
}).overrideAttrs
  (oldAttrs: {
    passthru = oldAttrs.passthru // {
      inherit server;
    };
    # Shared Electron must register the packaged launcher so sign-in callbacks reopen T3 Code.
    buildCommand = oldAttrs.buildCommand + ''
      # The app registers itself for t3code:// sign-in links with these tools (NixOS/nixpkgs#555921).
      wrapProgram "$out/bin/t3code-desktop" \
        --set T3CODE_DESKTOP_LAUNCHER_PATH "$out/bin/t3code-desktop" \
        --prefix PATH : "${
          lib.makeBinPath [
            desktop-file-utils
            xdg-utils
          ]
        }"
    '';
  })
