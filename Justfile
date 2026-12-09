default:
	@just --list

# Build release binary into dist/vergo
make:
	mkdir -p dist
	nim c -d:release -o:dist/vergo src/vergo.nim

# Build debug binary into dist/vergo
debug:
	mkdir -p dist
	nim c -o:dist/vergo src/vergo.nim

# Build and run install.sh
install: make
	./install.sh

# Build and run all unit and CLI tests
test: make
	nim c -r --path:src tests/test_git_ops.nim
	nim c -r --path:src tests/test_vergo_cli.nim

# Install vergo git hooks in this repository
hooks: make
	./dist/vergo hooks

# Remove build and test artifacts
clean:
	rm -rf dist nimcache tests/test_git_ops tests/test_vergo_cli
