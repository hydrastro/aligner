{
  description = "aligner — a C source formatter that aligns every line's symbols to column 80";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    dsa = {
      # Switch to github:hydrastro/dsa after the upstream repository is renamed.
      url = "github:hydrastro/ds";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, dsa }:
    let
      systems = builtins.attrNames dsa.packages;
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in {
      packages = forAllSystems (system:
        let
          pkgs = import nixpkgs { inherit system; };
          dsaPackage = dsa.packages.${system}.default;
        in rec {
          aligner = pkgs.stdenv.mkDerivation {
            pname = "aligner";
            version = "0.1.0";
            src = ./.;

            nativeBuildInputs = [ pkgs.gnumake pkgs.bash ];
            buildInputs = [ dsaPackage ];
            DSA_CFLAGS = "-I${dsaPackage}/include";
            DSA_LIBS = "-L${dsaPackage}/lib -ldsa -lm";

            enableParallelBuilding = true;

            buildPhase = ''
              runHook preBuild
              make -j$NIX_BUILD_CORES
              runHook postBuild
            '';

            doCheck = true;
            checkPhase = ''
              runHook preCheck
              make test
              runHook postCheck
            '';

            installPhase = ''
              install -Dm755 build/aligner $out/bin/aligner
            '';

            meta = with pkgs.lib; {
              description = "A C source formatter with a sense of humor about column 80";
              license = licenses.mit;
              platforms = platforms.unix;
            };
          };

          # Self-hosted: just compile the committed aligner.c with cc + libc.
          # No DSA dependency, no Makefile. The source is its own demonstration.
          aligner-self = pkgs.stdenv.mkDerivation {
            pname = "aligner-self";
            version = "0.1.0";
            src = ./.;
            nativeBuildInputs = [ pkgs.gcc ];
            buildPhase = ''
              cc -std=c99 -O2 -Wall -Wextra -Wpedantic -o aligner-self aligner.c
            '';
            installPhase = ''
              install -Dm755 aligner-self $out/bin/aligner
            '';
          };

          default = aligner;
        });

      checks = forAllSystems (system: {
        default = self.packages.${system}.aligner;
      });

      apps = forAllSystems (system: {
        default = {
          type = "app";
          program = "${self.packages.${system}.aligner}/bin/aligner";
        };
      });

      devShells = forAllSystems (system:
        let
          pkgs = import nixpkgs { inherit system; };
          dsaPackage = dsa.packages.${system}.default;
        in {
          default = pkgs.mkShell {
            name = "aligner-dev";
            packages = with pkgs; [
              gcc
              gnumake
              gdb
              valgrind
              clang-tools  # clangd for editor support
              bear         # for compile_commands.json
            ];

            buildInputs = [ dsaPackage ];
            DSA_CFLAGS = "-I${dsaPackage}/include";
            DSA_LIBS = "-L${dsaPackage}/lib -ldsa -lm";
          };
        });
    };
}
