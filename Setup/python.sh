# Validate a native interpreter before creating an optional runtime.
require_python() {
    local executable="$1" minor="$2" variable="$3"
    if ! command -v "$executable" >/dev/null 2>&1 ||
       ! "$executable" -c 'import platform, sys; sys.exit(not (sys.version_info[:2] == (3, int(sys.argv[1])) and platform.system() == "Darwin" and platform.machine() == "arm64"))' "$minor"; then
        echo "Install native Apple Silicon Python 3.$minor (brew install python@3.$minor), or set $variable to its executable." >&2
        exit 1
    fi
}
