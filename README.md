# t3code-nix

Nix packages for [T3 Code](https://github.com/pingdotgg/t3code) stable releases,
with patches that upstream does not have yet.

## Why

The `t3code` package in nixpkgs builds the upstream release as-is. We need
patches on top of it, such as direnv support for agents, while they wait for
upstream. This flake reuses the nixpkgs recipe with release-specific patches and
runtime configuration.

## How it fits together

```mermaid
flowchart LR
  upstream["pingdotgg/t3code<br/>stable tag (v0.1.11)"]
  fork["OSSystems/t3code<br/>OSSystems patch series on v0.1.11<br/>(branch v0.1.11+ossystems)"]
  recipe["nixpkgs<br/>t3code recipe"]
  patches["packages/t3code/patches"]
  pkg["packages/t3code/package.nix"]
  out["packages.&lt;system&gt;.t3code<br/>overlays.default"]

  upstream -- "base" --> fork
  fork -- "git format-patch" --> patches
  upstream -- "source" --> pkg
  recipe -- "override" --> pkg
  patches --> pkg
  pkg --> out
```

## Use

```sh
nix build github:OSSystems/t3code-nix
nix run github:OSSystems/t3code-nix#t3code
```

Or add `overlays.default` to your nixpkgs. It replaces `t3code`.

## Preview browser

T3 Code's browser previews and HTML rendering use nixpkgs `chromium` instead of
the Chrome for Testing build it would download, which cannot run on NixOS. This
carries [nixpkgs#582335](https://github.com/NixOS/nixpkgs/pull/582335) until it
merges. Chromium security updates arrive with nixpkgs, independently of T3 Code
releases.

## Packages

Each directory in `packages/` with a `package.nix` is one package. A package
with the same name as a nixpkgs package receives the nixpkgs one and overrides
it.
