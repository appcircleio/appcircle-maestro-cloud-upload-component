#!/usr/bin/env bats
# Unit tests for main.sh. Run with: bats test/
# curl and maestro are always stubbed; tests only touch $BATS_TEST_TMPDIR.

bats_require_minimum_version 1.5.0

MAIN_SH="$BATS_TEST_DIRNAME/../main.sh"

setup() {
    TMP="$BATS_TEST_TMPDIR"
    STUB_LOG="$TMP/calls.log"
    MAESTRO_ARGS="$TMP/maestro_args"
    : > "$STUB_LOG"
    export STUB_LOG MAESTRO_ARGS

    # Executable stubs for subprocess runs of main.sh.
    STUB_BIN="$TMP/bin"
    mkdir -p "$STUB_BIN"
    # curl prints nothing, so the piped installer script is empty.
    cat > "$STUB_BIN/curl" <<'STUB'
#!/bin/bash
echo "curl $*" >> "$STUB_LOG"
STUB
    # maestro records one argument per line; optionally writes a report and fails.
    cat > "$STUB_BIN/maestro" <<'STUB'
#!/bin/bash
echo "maestro $*" >> "$STUB_LOG"
printf '%s\n' "$@" > "$MAESTRO_ARGS"
if [ -n "${MAESTRO_STUB_REPORT:-}" ]; then echo "<testsuites/>" > "$MAESTRO_STUB_REPORT"; fi
exit "${MAESTRO_STUB_EXIT:-0}"
STUB
    chmod +x "$STUB_BIN"/*

    # Sandbox for subprocess runs.
    mkdir -p "$TMP/home" "$TMP/repo" "$TMP/output"

    # Load the functions only; the guarded main() must not run.
    source "$MAIN_SH"
}

# run_main [VAR=value | -u VAR]...: run main.sh as a subprocess with stubs first on PATH
# and a clean AC_* env. Baseline required inputs are set unless overridden or unset.
run_main() {
    local -a unsets=(
        -u AC_MAESTRO_UPLOAD_NAME -u AC_MAESTRO_ASYNC -u AC_MAESTRO_ENV
        -u AC_MAESTRO_ANDROID_API_LEVEL -u AC_MAESTRO_INCLUDE_TAGS -u AC_MAESTRO_EXCLUDE_TAGS
        -u AC_MAESTRO_EXPORT_TEST_REPORT -u AC_MAESTRO_EXPORT_OUTPUT -u AC_MAESTRO_MAPPING_FILE
        -u AC_MAESTRO_BRANCH -u AC_MAESTRO_REPO_NAME -u AC_MAESTRO_REPO_OWNER
        -u AC_MAESTRO_PULL_ID -u AC_MAESTRO_CLI_VERSION -u MAESTRO_VERSION
    )
    local -a sets=(
        PATH="$STUB_BIN:$PATH"
        HOME="$TMP/home"
        AC_REPOSITORY_DIR="$TMP/repo"
        AC_OUTPUT_DIR="$TMP/output"
        AC_MAESTRO_API_KEY="key"
        AC_MAESTRO_APP_FILE="app.apk"
        AC_MAESTRO_WORKSPACE=".maestro"
    )
    local -a kept
    local item
    while [ $# -gt 0 ]; do
        if [ "$1" = "-u" ]; then
            unsets+=(-u "$2")
            kept=()
            for item in "${sets[@]}"; do
                [[ "$item" == "$2="* ]] || kept+=("$item")
            done
            sets=("${kept[@]}")
            shift 2
        else
            sets+=("$1")
            shift
        fi
    done
    run --separate-stderr env "${unsets[@]}" "${sets[@]}" bash "$MAIN_SH"
}

# assert_maestro_args <expected args...>: compare the args the maestro stub received.
assert_maestro_args() {
    local expected
    expected=$(printf '%s\n' "$@")
    if [ "$(cat "$MAESTRO_ARGS")" != "$expected" ]; then
        echo "expected maestro args:" >&2; echo "$expected" >&2
        echo "actual maestro args:" >&2; cat "$MAESTRO_ARGS" >&2
        return 1
    fi
}

# refute_grep <pattern> <file>: fail if the fixed string appears in file.
# (A bare `! grep` does not fail a bats test unless it is the last command.)
refute_grep() {
    if grep -qF -- "$1" "$2"; then
        echo "unexpected '$1' in $2:" >&2
        cat "$2" >&2
        return 1
    fi
}

# ---------------------------------------------------------------------------
# Sourcing
# ---------------------------------------------------------------------------

@test "sourcing main.sh defines functions without running main" {
    run --separate-stderr bash -c 'source "$1"; type -t run_maestro_cloud; echo "api_key=${api_key-unset}"' _ "$MAIN_SH"
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "function" ]
    [ "${lines[1]}" = "api_key=unset" ]
    [ -z "$stderr" ]
}

# ---------------------------------------------------------------------------
# require_env
# ---------------------------------------------------------------------------

@test "require_env: succeeds silently when the variable is set" {
    FOO=bar
    run --separate-stderr require_env FOO
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [ -z "$stderr" ]
}

@test "require_env: fails with a message when the variable is missing" {
    unset FOO
    run --separate-stderr require_env FOO
    [ "$status" -eq 1 ]
    [ "$stderr" = "ERROR: Required environment variable 'FOO' is missing or empty." ]
}

@test "require_env: fails with a message when the variable is empty" {
    FOO=""
    run --separate-stderr require_env FOO
    [ "$status" -eq 1 ]
    [ "$stderr" = "ERROR: Required environment variable 'FOO' is missing or empty." ]
}

@test "require_env: fails with a message when no name is given" {
    run --separate-stderr require_env
    [ "$status" -eq 1 ]
    [ "$stderr" = "ERROR: require_env: no variable name given." ]
}

# ---------------------------------------------------------------------------
# validate_inputs
# ---------------------------------------------------------------------------

@test "validate_inputs: succeeds when all required inputs are set" {
    AC_MAESTRO_API_KEY=key AC_MAESTRO_APP_FILE=app.apk AC_MAESTRO_WORKSPACE=.maestro
    run --separate-stderr validate_inputs
    [ "$status" -eq 0 ]
    [ -z "$stderr" ]
}

@test "validate_inputs: fails on the first missing required input" {
    unset AC_MAESTRO_API_KEY AC_MAESTRO_APP_FILE AC_MAESTRO_WORKSPACE
    run --separate-stderr validate_inputs
    [ "$status" -eq 1 ]
    [ "$stderr" = "ERROR: Required environment variable 'AC_MAESTRO_API_KEY' is missing or empty." ]
}

# ---------------------------------------------------------------------------
# load_inputs
# ---------------------------------------------------------------------------

@test "load_inputs: maps every AC_MAESTRO_* input to its script variable" {
    AC_MAESTRO_API_KEY=k AC_MAESTRO_APP_FILE=a AC_MAESTRO_WORKSPACE=w AC_MAESTRO_UPLOAD_NAME=n
    AC_MAESTRO_ASYNC=true AC_MAESTRO_ENV="A=1" AC_MAESTRO_ANDROID_API_LEVEL=30
    AC_MAESTRO_INCLUDE_TAGS=i AC_MAESTRO_EXCLUDE_TAGS=x AC_MAESTRO_EXPORT_TEST_REPORT=true
    AC_MAESTRO_EXPORT_OUTPUT=o AC_MAESTRO_MAPPING_FILE=m AC_MAESTRO_BRANCH=b
    AC_MAESTRO_REPO_NAME=rn AC_MAESTRO_REPO_OWNER=ro AC_MAESTRO_PULL_ID=7 AC_MAESTRO_CLI_VERSION=1.0

    load_inputs

    [ "$api_key" = k ]; [ "$app_file" = a ]; [ "$workspace" = w ]; [ "$upload_name" = n ]
    [ "$async" = true ]; [ "$env" = "A=1" ]; [ "$android_api_level" = 30 ]
    [ "$include_tags" = i ]; [ "$exclude_tags" = x ]; [ "$export_test_report" = true ]
    [ "$export_output" = o ]; [ "$mapping_file" = m ]; [ "$branch" = b ]
    [ "$repo_name" = rn ]; [ "$repo_owner" = ro ]; [ "$pull_request_id" = 7 ]
    [ "$maestro_cli_version" = 1.0 ]
}

@test "load_inputs: missing inputs become empty variables" {
    unset AC_MAESTRO_UPLOAD_NAME AC_MAESTRO_ENV AC_MAESTRO_CLI_VERSION
    load_inputs
    [ -z "$upload_name" ]
    [ -z "$env" ]
    [ -z "$maestro_cli_version" ]
}

# ---------------------------------------------------------------------------
# build_env_args
# ---------------------------------------------------------------------------

@test "build_env_args: turns newline separated pairs into -e flags" {
    run build_env_args $'VAR1=1\nVAR2=2'
    [ "$status" -eq 0 ]
    [ "$output" = "-e VAR1=1 -e VAR2=2 " ]
}

@test "build_env_args: also splits on spaces" {
    run build_env_args "VAR1=1 VAR2=2"
    [ "$output" = "-e VAR1=1 -e VAR2=2 " ]
}

@test "build_env_args: empty input produces no flags" {
    run build_env_args ""
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

# ---------------------------------------------------------------------------
# is_true
# ---------------------------------------------------------------------------

@test "is_true: prints true for 'true'" {
    run is_true true
    [ "$status" -eq 0 ]
    [ "$output" = "true" ]
}

@test "is_true: prints nothing for false, empty or other values" {
    for value in false "" TRUE yes 1; do
        run is_true "$value"
        [ "$status" -eq 0 ]
        [ -z "$output" ]
    done
}

# ---------------------------------------------------------------------------
# resolve_export_file
# ---------------------------------------------------------------------------

@test "resolve_export_file: defaults to report.xml when export is on and no output is given" {
    run resolve_export_file true ""
    [ "$status" -eq 0 ]
    [ "$output" = "report.xml" ]
}

@test "resolve_export_file: prints nothing when export is off" {
    run resolve_export_file "" ""
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "resolve_export_file: prints nothing when a custom output is given (existing behavior)" {
    run resolve_export_file true "custom.xml"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

# ---------------------------------------------------------------------------
# configure_maestro_version
# ---------------------------------------------------------------------------

@test "configure_maestro_version: exports MAESTRO_VERSION when a version is given" {
    unset MAESTRO_VERSION
    configure_maestro_version "1.39.0" > "$TMP/out"
    [ "$(cat "$TMP/out")" = "Maestro CLI version: 1.39.0" ]
    [ "$MAESTRO_VERSION" = "1.39.0" ]
}

@test "configure_maestro_version: uses latest and leaves MAESTRO_VERSION unset when empty" {
    unset MAESTRO_VERSION
    configure_maestro_version "" > "$TMP/out"
    [ "$(cat "$TMP/out")" = "Maestro CLI version not specified, using latest" ]
    [ -z "${MAESTRO_VERSION+set}" ]
}

# ---------------------------------------------------------------------------
# install_maestro_cli
# ---------------------------------------------------------------------------

@test "install_maestro_cli: pipes the Maestro installer into bash and adds it to PATH" {
    curl() { echo "curl $*" >> "$STUB_LOG"; echo "echo installer"; }
    bash() { echo "bash $*" >> "$STUB_LOG"; cat >> "$STUB_LOG"; }
    HOME="$TMP/home"
    local old_path=$PATH

    install_maestro_cli

    [ "$(cat "$STUB_LOG")" = "$(printf '%s\n' 'curl -Ls https://get.maestro.mobile.dev' 'bash ' 'echo installer')" ]
    [ "$PATH" = "$old_path:$TMP/home/.maestro/bin" ]
}

@test "install_maestro_cli: installer failure does not abort; maestro surfaces it later" {
    curl() { echo "curl $*" >> "$STUB_LOG"; return 6; }
    bash() { cat > /dev/null; return 1; }
    run install_maestro_cli
    [ "$status" -eq 0 ]
    grep -qF "curl -Ls https://get.maestro.mobile.dev" "$STUB_LOG"
}

# ---------------------------------------------------------------------------
# run_maestro_cloud
# ---------------------------------------------------------------------------

maestro() { printf '%s\n' "$@" > "$MAESTRO_ARGS"; return "${MAESTRO_STUB_EXIT:-0}"; }

@test "run_maestro_cloud: minimal command with only required inputs" {
    api_key=key app_file=app.apk workspace=.maestro
    run run_maestro_cloud
    [ "$status" -eq 0 ]
    assert_maestro_args cloud --apiKey key app.apk .maestro
}

@test "run_maestro_cloud: composes every optional flag in order" {
    api_key=key app_file=app.apk workspace=.maestro
    branch=main repo_name=repo repo_owner=owner mapping_file=mapping.txt
    upload_name="My upload" is_async=true pull_request_id=42 android_api_level=30
    include_tags=dev,pr exclude_tags=exp is_export=true export_file=report.xml
    env_list="-e A=1 -e B=2 "

    run run_maestro_cloud

    [ "$status" -eq 0 ]
    assert_maestro_args cloud --apiKey key \
        --branch main --repoName repo --repoOwner owner --mapping mapping.txt \
        --name "My upload" --async --pullRequestId 42 --android-api-level 30 \
        --include-tags dev,pr --exclude-tags exp --format junit --output report.xml \
        -e A=1 -e B=2 app.apk .maestro
}

@test "run_maestro_cloud: returns maestro's non-zero exit code" {
    api_key=key app_file=app.apk workspace=.maestro
    MAESTRO_STUB_EXIT=3
    run run_maestro_cloud
    [ "$status" -eq 3 ]
}

# ---------------------------------------------------------------------------
# export_test_results
# ---------------------------------------------------------------------------

@test "export_test_results: copies the report to <output_dir>/maestro/maestro_report.xml" {
    cd "$TMP"
    echo "<testsuites/>" > report.xml
    run export_test_results report.xml "$TMP/output"
    [ "$status" -eq 0 ]
    [ "$(cat "$TMP/output/maestro/maestro_report.xml")" = "<testsuites/>" ]
}

@test "export_test_results: does nothing when no export file is set" {
    run export_test_results "" "$TMP/output"
    [ "$status" -eq 0 ]
    [ ! -e "$TMP/output/maestro" ]
}

@test "export_test_results: does nothing when the report file was not produced" {
    cd "$TMP"
    run export_test_results report.xml "$TMP/output"
    [ "$status" -eq 0 ]
    [ ! -e "$TMP/output/maestro" ]
}

@test "export_test_results: fails with a message when the output dir is empty" {
    cd "$TMP"
    echo "<testsuites/>" > report.xml
    run --separate-stderr export_test_results report.xml ""
    [ "$status" -eq 1 ]
    [ "$stderr" = "ERROR: AC_OUTPUT_DIR is missing or empty; cannot export test report 'report.xml'." ]
}


# ---------------------------------------------------------------------------
# main.sh as a subprocess: baseline and exit codes
# ---------------------------------------------------------------------------

@test "main: baseline run with only required inputs succeeds" {
    run_main
    [ "$status" -eq 0 ]
    assert_maestro_args cloud --apiKey key app.apk .maestro
    grep -qxF "curl -Ls https://get.maestro.mobile.dev" "$STUB_LOG"
    [[ "$output" == *"Maestro CLI version not specified, using latest"* ]]
}

@test "main: propagates maestro's exit code" {
    run_main MAESTRO_STUB_EXIT=4
    [ "$status" -eq 4 ]
}

@test "main: aborts when the maestro report dir already exists (set -e on mkdir)" {
    mkdir -p "$TMP/output/maestro"
    run_main AC_MAESTRO_EXPORT_TEST_REPORT=true MAESTRO_STUB_REPORT="$TMP/repo/report.xml"
    [ "$status" -ne 0 ]
    [ ! -e "$TMP/output/maestro/maestro_report.xml" ]
}

@test "main: AC_MAESTRO_CLI_VERSION pins the installer version" {
    run_main AC_MAESTRO_CLI_VERSION=1.39.0
    [ "$status" -eq 0 ]
    [[ "$output" == *"Maestro CLI version: 1.39.0"* ]]
}

@test "main: AC_MAESTRO_EXPORT_OUTPUT set keeps the existing behavior (no --output, no copy)" {
    run_main AC_MAESTRO_EXPORT_TEST_REPORT=true AC_MAESTRO_EXPORT_OUTPUT=custom.xml
    [ "$status" -eq 0 ]
    assert_maestro_args cloud --apiKey key --format junit app.apk .maestro
    [ ! -e "$TMP/output/maestro" ]
}

# ---------------------------------------------------------------------------
# ENV validation: required inputs (missing and empty must fail before any work)
# ---------------------------------------------------------------------------

assert_required_failure() {
    local name=$1
    [ "$status" -eq 1 ]
    [ "$stderr" = "ERROR: Required environment variable '$name' is missing or empty." ]
    [ ! -s "$STUB_LOG" ]
}

@test "env: AC_MAESTRO_API_KEY missing" {
    run_main -u AC_MAESTRO_API_KEY
    assert_required_failure AC_MAESTRO_API_KEY
}

@test "env: AC_MAESTRO_API_KEY empty" {
    run_main AC_MAESTRO_API_KEY=
    assert_required_failure AC_MAESTRO_API_KEY
}

@test "env: AC_MAESTRO_APP_FILE missing" {
    run_main -u AC_MAESTRO_APP_FILE
    assert_required_failure AC_MAESTRO_APP_FILE
}

@test "env: AC_MAESTRO_APP_FILE empty" {
    run_main AC_MAESTRO_APP_FILE=
    assert_required_failure AC_MAESTRO_APP_FILE
}

@test "env: AC_MAESTRO_WORKSPACE missing" {
    run_main -u AC_MAESTRO_WORKSPACE
    assert_required_failure AC_MAESTRO_WORKSPACE
}

@test "env: AC_MAESTRO_WORKSPACE empty" {
    run_main AC_MAESTRO_WORKSPACE=
    assert_required_failure AC_MAESTRO_WORKSPACE
}

# ---------------------------------------------------------------------------
# ENV validation: optional inputs (missing or empty omits the flag; set adds it)
# ---------------------------------------------------------------------------

@test "env: AC_MAESTRO_UPLOAD_NAME missing or empty omits --name" {
    run_main
    [ "$status" -eq 0 ]; refute_grep "--name" "$MAESTRO_ARGS"
    run_main AC_MAESTRO_UPLOAD_NAME=
    [ "$status" -eq 0 ]; refute_grep "--name" "$MAESTRO_ARGS"
    run_main AC_MAESTRO_UPLOAD_NAME="Nightly run"
    [ "$status" -eq 0 ]
    assert_maestro_args cloud --apiKey key --name "Nightly run" app.apk .maestro
}

@test "env: AC_MAESTRO_ASYNC missing, empty or false omits --async" {
    run_main
    [ "$status" -eq 0 ]; refute_grep "--async" "$MAESTRO_ARGS"
    run_main AC_MAESTRO_ASYNC=
    [ "$status" -eq 0 ]; refute_grep "--async" "$MAESTRO_ARGS"
    run_main AC_MAESTRO_ASYNC=false
    [ "$status" -eq 0 ]; refute_grep "--async" "$MAESTRO_ARGS"
    run_main AC_MAESTRO_ASYNC=true
    [ "$status" -eq 0 ]
    assert_maestro_args cloud --apiKey key --async app.apk .maestro
}

@test "env: AC_MAESTRO_ENV missing or empty passes no -e flags" {
    run_main
    [ "$status" -eq 0 ]; refute_grep "-e" "$MAESTRO_ARGS"
    run_main AC_MAESTRO_ENV=
    [ "$status" -eq 0 ]; refute_grep "-e" "$MAESTRO_ARGS"
    run_main AC_MAESTRO_ENV=$'VAR1=1\nVAR2=2'
    [ "$status" -eq 0 ]
    assert_maestro_args cloud --apiKey key -e VAR1=1 -e VAR2=2 app.apk .maestro
}

@test "env: AC_MAESTRO_ANDROID_API_LEVEL missing or empty omits --android-api-level" {
    run_main
    [ "$status" -eq 0 ]; refute_grep "--android-api-level" "$MAESTRO_ARGS"
    run_main AC_MAESTRO_ANDROID_API_LEVEL=
    [ "$status" -eq 0 ]; refute_grep "--android-api-level" "$MAESTRO_ARGS"
    run_main AC_MAESTRO_ANDROID_API_LEVEL=33
    [ "$status" -eq 0 ]
    assert_maestro_args cloud --apiKey key --android-api-level 33 app.apk .maestro
}

@test "env: AC_MAESTRO_INCLUDE_TAGS missing or empty omits --include-tags" {
    run_main
    [ "$status" -eq 0 ]; refute_grep "--include-tags" "$MAESTRO_ARGS"
    run_main AC_MAESTRO_INCLUDE_TAGS=
    [ "$status" -eq 0 ]; refute_grep "--include-tags" "$MAESTRO_ARGS"
    run_main AC_MAESTRO_INCLUDE_TAGS=dev,pull-request
    [ "$status" -eq 0 ]
    assert_maestro_args cloud --apiKey key --include-tags dev,pull-request app.apk .maestro
}

@test "env: AC_MAESTRO_EXCLUDE_TAGS missing or empty omits --exclude-tags" {
    run_main
    [ "$status" -eq 0 ]; refute_grep "--exclude-tags" "$MAESTRO_ARGS"
    run_main AC_MAESTRO_EXCLUDE_TAGS=
    [ "$status" -eq 0 ]; refute_grep "--exclude-tags" "$MAESTRO_ARGS"
    run_main AC_MAESTRO_EXCLUDE_TAGS=experimental
    [ "$status" -eq 0 ]
    assert_maestro_args cloud --apiKey key --exclude-tags experimental app.apk .maestro
}

@test "env: AC_MAESTRO_EXPORT_TEST_REPORT missing, empty or false skips the JUnit report" {
    run_main
    [ "$status" -eq 0 ]; refute_grep "--format" "$MAESTRO_ARGS"
    run_main AC_MAESTRO_EXPORT_TEST_REPORT=
    [ "$status" -eq 0 ]; refute_grep "--format" "$MAESTRO_ARGS"
    run_main AC_MAESTRO_EXPORT_TEST_REPORT=false
    [ "$status" -eq 0 ]; refute_grep "--format" "$MAESTRO_ARGS"
    [ ! -e "$TMP/output/maestro" ]
}

@test "env: AC_MAESTRO_EXPORT_TEST_REPORT=true writes and exports report.xml" {
    run_main AC_MAESTRO_EXPORT_TEST_REPORT=true MAESTRO_STUB_REPORT="$TMP/repo/report.xml"
    [ "$status" -eq 0 ]
    assert_maestro_args cloud --apiKey key --format junit --output report.xml app.apk .maestro
    [ "$(cat "$TMP/output/maestro/maestro_report.xml")" = "<testsuites/>" ]
}

@test "env: AC_OUTPUT_DIR empty fails the export with a message" {
    run_main AC_MAESTRO_EXPORT_TEST_REPORT=true MAESTRO_STUB_REPORT="$TMP/repo/report.xml" AC_OUTPUT_DIR=
    [ "$status" -eq 1 ]
    [[ "$stderr" == *"ERROR: AC_OUTPUT_DIR is missing or empty; cannot export test report 'report.xml'."* ]]
}
