#!/bin/bash

# args: privkey, privkey pwd, tags or dev

# config
root=`pwd`
build="composer-src"
buildscript="bin/compile"
buildphar="composer.phar"
target="web"
repo="https://github.com/composer/composer.git"
composer="composer"
privkeypath="$2"
privkeypwd="$3"

if [ "" == "$1" ]
then
    echo "Missing arg1: target (dev or tags)"
    exit 1
fi

if [ "" == "$2" ]
then
    echo "Missing arg2: path to private key"
    exit 1
fi

if [ "" == "$3" ]
then
    if [ "tags" == "$1" ]
    then
        echo -n 'Password: '
        stty -echo
        read -r privkeypwd
        stty echo

        if [ "" == "$privkeypwd" ]
        then
            echo ''
            echo 'No pwd pasted in'
            exit 1
        fi

        echo ''
        echo 'Building versions'
    else
        echo "Missing arg3: password for private key"
        exit 1
    fi
fi

set -euo pipefail

# cron runs this every few minutes, and an overlapping run (e.g. during a compression backfill)
# corrupts the build outputs
mkdir -p "$root/var"
exec 9> "$root/var/update.lock"
if ! flock -n 9; then
    echo "update.sh is already running, skipping"
    exit 0
fi

# Writes zopfli-gzipped and brotli copies next to a phar, with the phar's mtime, unless up to date.
# Missing tools only skip the copies so a phar build never fails on them.
# A copy that can't be regenerated is removed, so a stale one is never served for a newer phar.
compress_phar() {
    local phar="$1"
    if [ ! -s "$phar.gz" ] || [ "$phar" -nt "$phar.gz" ]; then
        compress_to "$phar" "$phar.gz" pigz -11 -c || compress_to "$phar" "$phar.gz" zopfli -c ||
            { rm -f "$phar.gz"; echo "pigz and zopfli missing or failed, skipping $phar.gz"; }
    fi
    if [ ! -s "$phar.br" ] || [ "$phar" -nt "$phar.br" ]; then
        compress_to "$phar" "$phar.br" brotli -q 11 -w 24 -c ||
            { rm -f "$phar.br"; echo "brotli missing or failed, skipping $phar.br"; }
    fi
    return 0
}

# usage: compress_to phar output command [args...]
compress_to() {
    local phar="$1" out="$2"
    shift 2
    command -v "$1" > /dev/null || return 1
    local tmp="$out.tmp.$$"
    # touch -c so a vanished tmp file is never recreated empty and moved into place
    if "$@" "$phar" > "$tmp" && [ -s "$tmp" ] && touch -c -r "$phar" "$tmp" && mv "$tmp" "$out"; then
        return 0
    fi
    rm -f "$tmp"
    return 1
}

# init
if [ ! -d "$root/$build" ]
then
    cd $root
    git clone $repo $build
fi

cd "$root/$build"

# update main
git fetch -q origin
git fetch --tags -q origin
git checkout main -q --force
git rebase -q origin/main > /dev/null

version=`git log --pretty="%H" -n1 HEAD`
touch "$root/$target/version"

# create latest dev build
if [ "dev" == "$1" ]
then
    if [ ! -f "$root/$target/$version" -o "$version" != "`cat \"$root/$target/version\"`" ]
    then
        rm -rf vendor && \
        $composer install -q --no-dev && \
        php -d phar.readonly=0 $buildscript && \
        touch --date="`git log -n1 --pretty=%ci HEAD`" "$buildphar" && \
        php "$root/bin/sign.php" "$buildphar" "$root/$privkeypath" "$privkeypwd" && \
        sha256sum "$buildphar" > "$buildphar.sha256sum" && \
        rm -f "$buildphar.gz" "$buildphar.br" && compress_phar "$buildphar" && \
        git reset --hard -q $version && \
        mv "$buildphar.sig" "$root/$target/$buildphar.sig" && \
        mv "$buildphar.sha256sum" "$root/$target/$buildphar.sha256sum" && \
        (if [ -f "$buildphar.gz" ]; then mv "$buildphar.gz" "$root/$target/$buildphar.gz"; else rm -f "$root/$target/$buildphar.gz"; fi) && \
        (if [ -f "$buildphar.br" ]; then mv "$buildphar.br" "$root/$target/$buildphar.br"; else rm -f "$root/$target/$buildphar.br"; fi) && \
        mv "$buildphar" "$root/$target/$buildphar" && \
        echo $version > "$root/$target/version_new" && \
        mv "$root/$target/version_new" "$root/$target/version"
    fi
fi

# create tagged releases
for version in `git tag`; do
    if [ ! -f "$root/$target/download/$version/$buildphar" ]
    then
        if [ "tags" != "$1" ]
        then
            echo "$version was found but not built, build should be ran manually to get the correct signature"
        else
            if [[ "$version" == 2.2* ]]; then
                php="php8.0"
            else
                php="php"
            fi
            mkdir -p "$root/$target/download/$version/"
            git checkout $version -q && \
            rm -rf vendor && \
            $composer install -q --no-dev && \
            $php -d phar.readonly=0 $buildscript && \
            touch --date="`git log -n1 --pretty=%ci $version`" "$buildphar" && \
            php "$root/bin/sign.php" "$buildphar" "$root/$privkeypath" "$privkeypwd" && \
            git reset --hard -q $version && \
            mv "$buildphar.sig" "$root/$target/download/$version/$buildphar.sig" && \
            mv "$buildphar" "$root/$target/download/$version/$buildphar"
            cd "$root/$target/download/$version" && sha256sum "$buildphar" > "$buildphar.sha256sum" && rm -f "$buildphar.gz" "$buildphar.br" && compress_phar "$buildphar" && cd -
            echo "$target/download/$version/$buildphar (and .sig) was just built and should be committed to the repo"
        fi
    else
        touch --date="`git log -n1 --pretty=%ci $version`" "$root/$target/download/$version/$buildphar"
        compress_phar "$root/$target/download/$version/$buildphar"
    fi
done

git checkout main -q --force

lastStableVersion=$(ls "$root/$target/download" | grep -E '^2\.([3-9]|[0-9]{2})\.[0-9]+$' | xargs -I@ git log --format=format:"%ai @%n" -1 @ | sort -r | head -1 | awk '{print $4}')
lastStableV1Version=$(ls "$root/$target/download" | grep -E '^1\.[0-9.]+$' | xargs -I@ git log --format=format:"%ai @%n" -1 @ | sort -r | head -1 | awk '{print $4}')
lastStableV22Version=$(ls "$root/$target/download" | grep -E '^2\.2\.[0-9.]+$' | xargs -I@ git log --format=format:"%ai @%n" -1 @ | sort -r | head -1 | awk '{print $4}')
lastV2Version=$(ls "$root/$target/download" | grep -E '^2\.([3-9]|[0-9]{2})' | xargs -I@ git log --format=format:"%ai @%n" -1 @ | sort -r | head -1 | awk '{print $4}')
lastSnapshot=$(head -c40 "$root/$target/version")
if [ "$(ls "$root/$target/download" | grep -E '^2\.[0-9.]+$')" == "" ]
then
    # Use preview so long as there is no stable version
    lastStableV2Version=$(ls "$root/$target/download" | grep -E '^2\.' | xargs -I@ git log --format=format:"%ai @%n" -1 @ | sort -r | head -1 | awk '{print $4}')
    lastStableV2VersionPath="/download/$lastStableV2Version/composer.phar"
else
    lastStableV2Version=$(ls "$root/$target/download" | grep -E '^2\.([3-9]|[0-9]{2})\.[0-9]+$' | xargs -I@ git log --format=format:"%ai @%n" -1 @ | sort -r | head -1 | awk '{print $4}')
    lastStableV2VersionPath="/download/$lastStableV2Version/composer.phar"
fi

# web/versions is generated from a single source of truth in src/Version/Versions.php.
# Each maintained LTS line is passed as its own *_lts argument (add more as needed).
php "$root/bin/generate-versions.php" \
    "stable=$lastStableVersion" "v1=$lastStableV1Version" "v2_2_lts=$lastStableV22Version" \
    "preview=$lastV2Version" "v2=$lastStableV2Version" "v2Path=$lastStableV2VersionPath" \
    "snapshot=$lastSnapshot" \
    > "$root/$target/versions_new" && mv "$root/$target/versions_new" "$root/$target/versions"
rm -f "$root/$target/stable"
