#!/bin/sh

# Metadata
export MDEV_CI="appcircle"

MAESTRO_INSTALL_URL="https://get.maestro.mobile.dev"

# require_env <name>: fail with context if a required variable is missing or empty.
require_env() {
    local name=$1
    if [[ -z "$name" ]]; then
        echo "ERROR: require_env: no variable name given." >&2
        return 1
    fi
    if [[ -z "${!name:-}" ]]; then
        echo "ERROR: Required environment variable '$name' is missing or empty." >&2
        return 1
    fi
}

# validate_inputs: check every input marked isRequired in component.yaml.
validate_inputs() {
    require_env AC_MAESTRO_API_KEY || return 1
    require_env AC_MAESTRO_APP_FILE || return 1
    require_env AC_MAESTRO_WORKSPACE || return 1
}

# load_inputs: map Appcircle inputs to script variables.
load_inputs() {
    api_key=$AC_MAESTRO_API_KEY
    app_file=$AC_MAESTRO_APP_FILE
    workspace=$AC_MAESTRO_WORKSPACE
    upload_name=$AC_MAESTRO_UPLOAD_NAME
    async=$AC_MAESTRO_ASYNC
    env=$AC_MAESTRO_ENV
    android_api_level=$AC_MAESTRO_ANDROID_API_LEVEL
    include_tags=$AC_MAESTRO_INCLUDE_TAGS
    exclude_tags=$AC_MAESTRO_EXCLUDE_TAGS
    export_test_report=$AC_MAESTRO_EXPORT_TEST_REPORT
    export_output=$AC_MAESTRO_EXPORT_OUTPUT
    mapping_file=$AC_MAESTRO_MAPPING_FILE
    branch=$AC_MAESTRO_BRANCH
    repo_name=$AC_MAESTRO_REPO_NAME
    repo_owner=$AC_MAESTRO_REPO_OWNER
    pull_request_id=$AC_MAESTRO_PULL_ID
    maestro_cli_version=$AC_MAESTRO_CLI_VERSION
}

# build_env_args <env>: turn newline/space separated VAR=value pairs into "-e VAR=value " flags.
build_env_args() {
    local env_value=$1
    local envs e
    local env_list=""
    envs=$(echo $env_value | tr "\n" "\n")
    for e in $envs
    do
        env_list+="-e $e "
    done
    printf '%s' "$env_list"
}

# is_true <value>: print "true" only when value is exactly "true".
is_true() {
    [[ "$1" == "true" ]] && echo "true"
    return 0
}

# resolve_export_file <is_export> <export_output>: report file name passed to --output.
resolve_export_file() {
    local is_export=$1
    local export_output=$2
    if [[ "$is_export" == "true" ]]; then
        if [[ -z "$export_output" ]]; then
            echo "report.xml"
        fi
    fi
    return 0
}

# configure_maestro_version <version>: pin the Maestro CLI version, or use latest when empty.
configure_maestro_version() {
    local version=$1
    if [[ -z "$version" ]]; then
        echo "Maestro CLI version not specified, using latest"
    else
        echo "Maestro CLI version: $version"
        export MAESTRO_VERSION=$version;
    fi
}

# install_maestro_cli: download and run the Maestro installer, then add it to PATH.
install_maestro_cli() {
    curl -Ls "$MAESTRO_INSTALL_URL" | bash
    export PATH="$PATH":"$HOME/.maestro/bin"
}

# run_maestro_cloud: upload the app and flows to Maestro Cloud using the loaded inputs.
run_maestro_cloud() {
    maestro cloud \
    --apiKey $api_key \
    ${branch:+--branch "$branch"} \
    ${repo_name:+--repoName "$repo_name"} \
    ${repo_owner:+--repoOwner "$repo_owner"} \
    ${mapping_file:+--mapping "$mapping_file"} \
    ${upload_name:+--name "$upload_name"} \
    ${is_async:+--async} \
    ${pull_request_id:+--pullRequestId "$pull_request_id"} \
    ${android_api_level:+--android-api-level "$android_api_level"} \
    ${include_tags:+--include-tags "$include_tags"} \
    ${exclude_tags:+--exclude-tags "$exclude_tags"} \
    ${is_export:+--format "junit"} \
    ${export_file:+--output "$export_file"} \
    ${env_list:+ $env_list} \
    $app_file $workspace
}

# export_test_results <export_file> <output_dir>: copy the JUnit report to <output_dir>/maestro.
export_test_results() {
    local export_file=$1
    local output_dir=$2
    if [[ -n "$export_file" && -f "$export_file" ]]; then
        if [[ -z "$output_dir" ]]; then
            echo "ERROR: AC_OUTPUT_DIR is missing or empty; cannot export test report '$export_file'." >&2
            return 1
        fi
        test_run_dir="$output_dir/maestro"
        mkdir "$test_run_dir"
        cp "$export_file" "$test_run_dir/maestro_report.xml"
    fi
}

main() {
    validate_inputs || exit 1
    load_inputs

    # Parse env variables
    env_list=$(build_env_args "$env")

    # Refine variables
    is_async=$(is_true "$async")
    is_export=$(is_true "$export_test_report")

    # Test report file
    export_file=$(resolve_export_file "$is_export" "$export_output")

    set -ex

    # Change to source directory
    cd $AC_REPOSITORY_DIR

    # Maestro version
    configure_maestro_version "$maestro_cli_version"

    # Install maestro CLI
    install_maestro_cli

    # Run Maestro Cloud
    EXIT_CODE=0

    run_maestro_cloud || EXIT_CODE=$?

    # Export test results
    export_test_results "$export_file" "$AC_OUTPUT_DIR"

    exit $EXIT_CODE
}

# Run only when executed directly; sourcing (e.g. from tests) just loads the functions.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
