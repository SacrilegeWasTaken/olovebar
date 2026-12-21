{
  description = "OLoveBar packages for macOS";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs = { self, nixpkgs }: let
    system = "aarch64-darwin";
    pkgs   = import nixpkgs { inherit system; };
    mkOlovebar = { version, sha256, releaseTag ? version, useUndmg ? false }: (if useUndmg then pkgs.stdenvNoCC else pkgs.stdenv).mkDerivation ({
      pname   = "olovebar";
      inherit version;

      src = pkgs.fetchurl {
        url    = "https://codeberg.org/sacrilegewastaken/olovebar/releases/download/${releaseTag}/OLoveBar.dmg";
        inherit sha256;
      };

      dontUnpack = !useUndmg;

      installPhase = if useUndmg then ''
        runHook preInstall
        mkdir -p "$out/Applications/OLoveBar.app"
        cp -R . "$out/Applications/OLoveBar.app"
        runHook postInstall
      '' else ''
        mkdir -p $out/Applications
        hdiutil attach "$src" -mountpoint /Volumes/OLoveBar -nobrowse -quiet
        cp -R "/Volumes/OLoveBar/OLoveBar.app" "$out/Applications/OLoveBar.app"
        hdiutil detach "/Volumes/OLoveBar" -quiet
      '';
    } // pkgs.lib.optionalAttrs useUndmg {
      nativeBuildInputs = [ pkgs.undmg ];
      sourceRoot = "OLoveBar.app";
      dontFixup = true;
    });

    latestVersion = "1.1.0-stable";
    latestHash    = "sha256-g/D+cRRlotyrAkuxm8bQZw8vElW9RCZFGvr3n4ij9O0=";
  in {
    packages.${system} = {
      olovebar = mkOlovebar {
        version = latestVersion;
        releaseTag = "1.1.0";
        sha256  = latestHash;
        useUndmg = true;
      };

      olovebar_1_1_0_stable = self.packages.${system}.olovebar;
      olovebar_1_0_0 = mkOlovebar {
        version = "1.0.0";
        sha256 = "sha256-h8NFF+cGDr/1KdxX0pUwbDwJ0msVozdlA/kNO30hQ+w=";
        useUndmg = true;
      };
      default = self.packages.${system}.olovebar;

      olovebar_0_3_5 = mkOlovebar {
        version = "0.3.5";
        sha256  = "sha256-bx11T5df1VHOD+dVoAFBDx9fdvtwukd46Hk9gF+4yOk=";
      };

      olovebar_0_3_6 = mkOlovebar {
        version = "0.3.6";
        sha256  = "sha256-YOPsgK0NO7YOuGRNb24QOWTa+RZXs2rVw1vaq5avO6s=";
      };

      olovebar_0_4_0 = mkOlovebar {
        version = "0.4.0";
        sha256  = "sha256-hrHzx/ZZKku7WNIBFjCc4oH8HcpjQBCPb6p3eVBS9fU=";
      };

      olovebar_0_4_1 = mkOlovebar {
        version = "0.4.1";
        sha256  = "sha256-b0uS3+R+OPFloILiiduv3eYYdDpX3XaoPBmKLJo/8pc=";
      };

      olovebar_0_5_0 = mkOlovebar {
        version = "0.5.0";
        sha256  = "sha256-zvDViO2DQpSsqLMKDla5/Af2MRQUtVehensrW3qglUY=";
      };

      olovebar_0_5_1 = mkOlovebar {
        version = "0.5.1";
        sha256  = "sha256-u/ahodEuaEKKGVSplfg5sL43YRIN9AuYpCqEd3L8D+M=";
      };

      olovebar_0_6_0 = mkOlovebar {
        version = "0.6.0";
        sha256 = "sha256-u/0cpH7MrxIeJd3a8G4N+x/iHecLqrt/8oHXJBjP/0SEM=";
      };
    };

  };
}
