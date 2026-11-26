python3 - <<'PY'
from pathlib import Path

# Replace one exact source block, stopping safely if the expected structure
# is different or if the change has already been applied.
def replace_once(path, old, new):
    text = path.read_text()
    if new in text:
        print(f"[OK] Already updated: {path}")
        return
    count = text.count(old)
    if count != 1:
        raise SystemExit(
            f"[STOP] Expected one matching block in {path}; found {count}. "
            "No further files will be edited."
        )
    path.write_text(text.replace(old, new, 1))
    print(f"[OK] Updated: {path}")


scripts = [
    Path("scripts/install/install_prereqs_macos.sh"),
    Path("tools/macos_installer.sh"),
]

# Update both the generated installer and its source template.
for path in scripts:
    # Describe the expanded Java and Maven toolchain in the installer header.
    replace_once(
        path,
        "#          clients     database clients: psql, mysql, mongosh; Java (YCSB workload)",
        "#          clients     database clients: psql, mysql, mongosh; Java JDK and Maven",
    )

    # Explain that Java is system-wide but Maven is installed per user.
    replace_once(
        path,
        "# your Mac password is asked once (Homebrew, Docker Desktop, Java, Go need it).",
        "# your Mac password is asked once (Homebrew, Docker Desktop, Java JDK, Go need it).\n"
        "# Maven is installed under the user's home directory and does not need sudo.",
    )

    # Pin the Maven release so every RunShore installation is reproducible.
    replace_once(
        path,
        'NODE_VERSION="${NODE_VERSION:-24.11.0}"',
        'NODE_VERSION="${NODE_VERSION:-24.11.0}"\n'
        '# Use the current stable Apache Maven 3 release; override only for testing.\n'
        'MAVEN_VERSION="${MAVEN_VERSION:-3.10.0}"',
    )

    # Provide a predictable per-user Maven location and make it available to
    # this installer process as well as future Terminal sessions.
    replace_once(
        path,
        'export PATH="${BREW_PREFIX}/bin:${BREW_PREFIX}/sbin:/usr/local/go/bin:/usr/local/bin:${PATH}"',
        'MAVEN_HOME="${HOME}/.local/opt/apache-maven"\n'
        'export MAVEN_HOME\n'
        'export PATH="${MAVEN_HOME}/bin:${HOME}/.local/bin:${BREW_PREFIX}/bin:${BREW_PREFIX}/sbin:/usr/local/go/bin:/usr/local/bin:${PATH}"',
    )

    # A Java runtime alone is not sufficient for compiling Java applications.
    # Require the Java launcher and compiler from a full JDK.
    replace_once(
        path,
        'c_java()     { java -version >/dev/null 2>&1; }   # /usr/bin/java is only a stub until a JDK exists',
        'c_java() {\n'
        '    # Check both the runtime and compiler; a JRE without javac is insufficient.\n'
        '    have java && have javac &&\n'
        '        java -version >/dev/null 2>&1 &&\n'
        '        javac -version >/dev/null 2>&1\n'
        '}\n'
        '\n'
        'c_maven() {\n'
        '    # Confirm that Maven 3 is executable, not merely that a file named mvn exists.\n'
        '    have mvn && mvn --version 2>/dev/null | grep -qE "^Apache Maven 3[.]" \n'
        '}',
    )

    # Install the Java 25 long-term-support JDK from the Temurin vendor package.
    replace_once(
        path,
        "i_java()    { cask_i temurin; }",
        "i_java()    { cask_i temurin@25; }",
    )

    # Add a direct Apache binary installation for Maven.
    # The published SHA-512 checksum is checked before the archive is extracted.
    replace_once(
        path,
        "i_java()    { cask_i temurin@25; }\n"
        "i_iterm()   { cask_i iterm2; }",
        r'''i_java()    { cask_i temurin@25; }

i_maven() {
    # Download the official Apache Maven binary archive and its SHA-512 file.
    # Maven is installed per user under ~/.local/opt, avoiding a Homebrew build.
    local base_url workdir archive checksum expected actual
    local install_dir stable_link

    base_url="https://dlcdn.apache.org/maven/maven-3/${MAVEN_VERSION}/binaries"
    workdir="$(mktemp -d "${TMPDIR:-/tmp}/runshore-maven.XXXXXX")"
    archive="${workdir}/apache-maven-${MAVEN_VERSION}-bin.tar.gz"
    checksum="${archive}.sha512"

    # Download the binary archive from the Apache distribution mirror.
    if ! curl -fsSL \
        "${base_url}/apache-maven-${MAVEN_VERSION}-bin.tar.gz" \
        -o "${archive}"; then
        echo "[FAIL] Apache Maven archive download failed."
        rm -rf "${workdir}"
        return 1
    fi

    # Retrieve the SHA-512 checksum published by Apache for this exact archive.
    if ! curl -fsSL \
        "https://downloads.apache.org/maven/maven-3/${MAVEN_VERSION}/binaries/apache-maven-${MAVEN_VERSION}-bin.tar.gz.sha512" \
        -o "${checksum}"; then
        echo "[FAIL] Apache Maven checksum download failed."
        rm -rf "${workdir}"
        return 1
    fi

    # Compare the downloaded archive against the official SHA-512 value.
    expected="$(awk 'NR == 1 { print $1; exit }' "${checksum}" | tr -d '\r\n')"
    actual="$(shasum -a 512 "${archive}" | awk '{ print $1 }')"

    if [[ ! "${expected}" =~ ^[[:xdigit:]]{128}$ ]]; then
        echo "[FAIL] Apache Maven checksum file has an unexpected format."
        rm -rf "${workdir}"
        return 1
    fi

    if [[ "${actual}" != "${expected}" ]]; then
        echo "[FAIL] Apache Maven SHA-512 verification failed; archive rejected."
        rm -rf "${workdir}"
        return 1
    fi

    # Confirm the archive can be read before extracting it.
    if ! tar -tzf "${archive}" >/dev/null 2>&1; then
        echo "[FAIL] Apache Maven archive is not a valid gzip tar file."
        rm -rf "${workdir}"
        return 1
    fi

    mkdir -p "${HOME}/.local/opt"
    install_dir="${HOME}/.local/opt/apache-maven-${MAVEN_VERSION}"
    stable_link="${MAVEN_HOME}"

    # Do not overwrite an unexpected existing directory or user-managed path.
    if [[ -e "${install_dir}" && ! -x "${install_dir}/bin/mvn" ]]; then
        echo "[FAIL] Maven installation directory exists but is incomplete:"
        echo "       ${install_dir}"
        rm -rf "${workdir}"
        return 1
    fi

    if [[ -e "${stable_link}" && ! -L "${stable_link}" ]]; then
        echo "[FAIL] Maven path exists and is not a symbolic link:"
        echo "       ${stable_link}"
        rm -rf "${workdir}"
        return 1
    fi

    # Extract only the binary distribution; source code is not built.
    if [[ ! -x "${install_dir}/bin/mvn" ]]; then
        tar -xzf "${archive}" -C "${workdir}"
        if [[ ! -x "${workdir}/apache-maven-${MAVEN_VERSION}/bin/mvn" ]]; then
            echo "[FAIL] Maven executable was not found in the extracted archive."
            rm -rf "${workdir}"
            return 1
        fi
        mv "${workdir}/apache-maven-${MAVEN_VERSION}" "${install_dir}"
    fi

    # Maintain a stable path so future version updates do not require a
    # different PATH entry in the user's shell profile.
    ln -sfn "${install_dir}" "${stable_link}"

    # Make Maven available to the installer's post-install verification step.
    export PATH="${stable_link}/bin:${PATH}"

    rm -rf "${workdir}"
}

i_iterm()   { cask_i iterm2; }''',
    )

    # Keep the existing clients group for compatibility with --only clients.
    # Maven is installed after the JDK because it requires Java.
    replace_once(
        path,
        'if want clients; then echo " Database clients"',
        'if want clients; then echo " Database clients / Java build tools"',
    )
    replace_once(
        path,
        '        step Java    c_java    i_java',
        '        step "Java JDK" c_java  i_java\n'
        '        step Maven       c_maven i_maven',
    )

    # Persist JAVA_HOME and the stable Maven path for future login shells.
    # Existing user-defined JAVA_HOME settings are preserved.
    replace_once(
        path,
        '''        grep -qs '/usr/local/go/bin' "${HOME}/.bash_profile" || printf 'export PATH="/usr/local/go/bin:$PATH"\\n' >> "${HOME}/.bash_profile"''',
        '''        grep -qs '/usr/local/go/bin' "${HOME}/.bash_profile" || printf 'export PATH="/usr/local/go/bin:$PATH"\\n' >> "${HOME}/.bash_profile"
        if want clients; then
            for rc in "${HOME}/.zprofile" "${HOME}/.bash_profile"; do
                if c_java && ! grep -qs 'JAVA_HOME=' "${rc}"; then
                    printf '\\nexport JAVA_HOME="$(/usr/libexec/java_home)"\\n' >> "${rc}"
                fi
                if [[ -x "${MAVEN_HOME}/bin/mvn" ]] && ! grep -qs '.local/opt/apache-maven/bin' "${rc}"; then
                    printf '\\nexport MAVEN_HOME="$HOME/.local/opt/apache-maven"\\nexport PATH="$MAVEN_HOME/bin:$PATH"\\n' >> "${rc}"
                fi
            done
        fi''',
    )

# Update the generated setup guide.
guide = Path("docs/CLIENT_SETUP.md")
replace_once(
    guide,
    "| Database clients | psql, mysql, mongosh, Java (for the MongoDB workload) |",
    "| Database clients | psql, mysql, mongosh |\n"
    "| Java build tools | Eclipse Temurin JDK 25 LTS (`java`, `javac`, `jar`, `javadoc`) and Apache Maven 3.10.0+ |",
)

replace_once(
    guide,
    "Anything already installed is left alone. Your Mac password is asked once\n"
    "(Homebrew, Docker Desktop, Java and Go install system-wide). The log is\n"
    "`~/dbplat-install.log`. On the first start of Docker Desktop, accept its terms\n"
    "in the Docker window.",
    "Anything already installed is left alone. Your Mac password is asked once\n"
    "(Homebrew, Docker Desktop, the JDK and Go install system-wide). Maven is\n"
    "installed under your home directory. The log is `~/dbplat-install.log`.\n"
    "On the first start of Docker Desktop, accept its terms in the Docker window.",
)

# Update the installer generator so future regenerations preserve the new
# Java/Maven documentation instead of restoring the old guide table.
generator = Path("tools/macos_installer.sh")
replace_once(
    generator,
    'open(p, "w").write(s)\nPY',
    '''old_tools = "| Database clients | psql, mysql, mongosh, Java (for the MongoDB workload) |"
new_tools = ("| Database clients | psql, mysql, mongosh |\\\\n"
             "| Java build tools | Eclipse Temurin JDK 25 LTS (`java`, `javac`, `jar`, `javadoc`) and Apache Maven 3.10.0+ |")
if old_tools in s:
    s = s.replace(old_tools, new_tools)
elif new_tools not in s:
    sys.exit("ANCHOR Java/Maven tools table not found")

old_password = ("Anything already installed is left alone. Your Mac password is asked once\\\\n"
                "(Homebrew, Docker Desktop, Java and Go install system-wide). The log is\\\\n"
                "`~/dbplat-install.log`. On the first start of Docker Desktop, accept its terms\\\\n"
                "in the Docker window.")
new_password = ("Anything already installed is left alone. Your Mac password is asked once\\\\n"
                "(Homebrew, Docker Desktop, the JDK and Go install system-wide). Maven is\\\\n"
                "installed under your home directory. The log is `~/dbplat-install.log`.\\\\n"
                "On the first start of Docker Desktop, accept its terms in the Docker window.")
if old_password in s:
    s = s.replace(old_password, new_password)
elif new_password not in s:
    sys.exit("ANCHOR installer password note not found")

open(p, "w").write(s)
PY''',
)

print("\n[OK] JDK and Maven installer changes applied.")
PY
