zypp() {
    LC_ALL=C ZYPP_PCK_PRELOAD=1 zypper --non-interactive "$@"
}

as_target_user() {
    local target_user=$1
    shift
    sudo -H -u "$target_user" -- env -u XDG_CONFIG_HOME -u XDG_DATA_HOME \
        -u XDG_CACHE_HOME -u XDG_RUNTIME_DIR -u DBUS_SESSION_BUS_ADDRESS "$@"
}

first_login_user() {
    awk -F : '$3 >= 1000 && $3 != 65534 && $6 != "/" && $7 !~ /\/(nologin|false)$/ { print $1; exit }'
}

repository_url() {
    awk -F '|' -v wanted="$1" '{
        alias = $2
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", alias)
        if (alias == wanted) {
            uri = $NF
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", uri)
            print uri
        }
    }'
}
