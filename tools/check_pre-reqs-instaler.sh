bash -n scripts/install/install_prereqs_macos.sh &&
bash -n tools/macos_installer.sh &&
git diff --check -- scripts/install/install_prereqs_macos.sh tools/macos_installer.sh docs/CLIENT_SETUP.md &&
bash scripts/install/install_prereqs_macos.sh --dry-run
