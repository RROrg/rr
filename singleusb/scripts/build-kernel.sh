#!/bin/sh
# Build the 5.10.55+ VS600HD single-USB kernel.
# Run from the root of the Synology 7.3-86009 linux-5.10.x source tree
# after applying patches/linux-5.10.55-kernel-singleusb.patch and copying
# configs/linux-5.10.55-geminilakevs.config to .config.
set -eu
KSRC="$(pwd)"
command -v gcc-12 >/dev/null 2>&1 || { echo "gcc-12 not found" >&2; exit 1; }

cat > /tmp/gcc-12-nowarn <<'EOF'
#!/bin/sh
exec /usr/bin/gcc-12 "$@" -Wno-use-after-free -Wno-deprecated-declarations
EOF
cat > /tmp/g++-12-nowarn <<'EOF'
#!/bin/sh
exec /usr/bin/g++-12 "$@" -Wno-use-after-free
EOF
chmod +x /tmp/gcc-12-nowarn /tmp/g++-12-nowarn

mkdir -p synology/certs
[ -s synology/certs/signing_key.pem ] || \
  openssl genrsa -out synology/certs/signing_key.pem 2048 >/dev/null 2>&1
[ -s synology/certs/trusted_certificates.pem ] || \
  openssl req -new -x509 -key synology/certs/signing_key.pem -out synology/certs/trusted_certificates.pem -days 3650 -subj /CN=RR >/dev/null 2>&1

scripts/config --disable DEBUG_INFO_BTF
make ARCH=x86_64 CC=/tmp/gcc-12-nowarn HOSTCC=/tmp/gcc-12-nowarn \
  CXX=/tmp/g++-12-nowarn HOSTCXX=/tmp/g++-12-nowarn olddefconfig
make ARCH=x86_64 CC=/tmp/gcc-12-nowarn HOSTCC=/tmp/gcc-12-nowarn \
  CXX=/tmp/g++-12-nowarn HOSTCXX=/tmp/g++-12-nowarn \
  KBUILD_BUILD_USER=RR KBUILD_BUILD_HOST=RROrg -j"$(nproc)" bzImage
cp -f vmlinux.symvers Module.symvers
make ARCH=x86_64 CC=/tmp/gcc-12-nowarn HOSTCC=/tmp/gcc-12-nowarn \
  CXX=/tmp/g++-12-nowarn HOSTCXX=/tmp/g++-12-nowarn \
  M=drivers/usb/storage KBUILD_MODPOST_WARN=1 modules
echo "built $KSRC/arch/x86/boot/bzImage and usb-storage/uas modules"
