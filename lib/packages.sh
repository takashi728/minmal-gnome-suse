zypp() {
    LC_ALL=C ZYPP_PCK_PRELOAD=1 zypper --non-interactive "$@"
}

add_cuda_repo() {
    local url=https://developer.download.nvidia.com/compute/cuda/repos/suse16/x86_64/
    local repos repo_url
    repos=$(zypp --no-refresh repos --uri)
    repo_url=$(cuda_repo_url <<<"$repos")
    if [[ -z $repo_url ]]; then
        zypp addrepo --check --refresh --no-gpgcheck "$url" cuda
    elif [[ ${repo_url%/} == "${url%/}" ]]; then
        zypp modifyrepo --enable --refresh cuda
    else
        die "The repository alias cuda already points to $repo_url."
    fi
}

select_cuda_branch() {
    local fallback=13-5 results
    if ! results=$(zypp --no-refresh search --details --repo cuda 'cuda-compiler-13-*'); then
        log "CUDA compiler search failed. Trying branch $fallback." >&2
        results=
    fi
    latest_cuda_branch "$fallback" <<<"$results"
}

check_driver_conflicts() {
    if rpm -q cuda >/dev/null || rpm -q cuda-drivers >/dev/null; then
        die 'Remove the CUDA driver metapackages before installing the G07 stack.'
    fi
}

prepare_repositories() {
    local cuda_mode=$1
    configure_zypp
    if ! rpm -q openSUSE-repos-Tumbleweed-NVIDIA >/dev/null; then
        zypp --gpg-auto-import-keys install --no-recommends --auto-agree-with-licenses \
            openSUSE-repos-Tumbleweed-NVIDIA
    fi
    if [[ $cuda_mode != skip-cuda ]]; then
        add_cuda_repo
    fi
}

refresh_repositories() {
    zypp --gpg-auto-import-keys refresh
}

preload_packages() {
    local preload_log=$1
    shift
    log "Package preload log: $preload_log"
    zypp --xmlout --no-refresh install --no-recommends --auto-agree-with-licenses \
        --download-only "$@" >"$preload_log"

    # The download pass uses the same cached metadata and solver options as the install.
    grep -q '^<install-summary[ >]' "$preload_log" || die "Missing Zypper transaction summary. See $preload_log."
    if grep -Eq '^[[:space:]]*<solvable type="package" name="(cuda|cuda-drivers(-[^"]+)?|cuda-13-[0-9]+)"' "$preload_log"; then
        die "Zypper selected a CUDA metapackage that could replace the G07 stack. See $preload_log."
    fi
}

install_preloaded_packages() {
    log 'Installing the preloaded packages.'
    zypp --no-refresh install --no-recommends --auto-agree-with-licenses "$@"
}

verify_cuda_compiler() {
    local cuda_release=$1
    local nvcc=/usr/local/cuda/bin/nvcc nvcc_version
    if [[ ! -x $nvcc ]] || ! nvcc_version=$("$nvcc" --version) ||
        [[ $nvcc_version != *"release $cuda_release,"* ]]; then
        update-alternatives --set cuda "/usr/local/cuda-$cuda_release"
        nvcc_version=$("$nvcc" --version)
    fi
    [[ $nvcc_version == *"release $cuda_release,"* ]] \
        || die "Expected CUDA ${cuda_release/./-} at $nvcc. Check the cuda alternatives selection."
}

installed_driver_version() {
    rpm -q --queryformat '%{VERSION}' nvidia-userspace-meta-G07
}
