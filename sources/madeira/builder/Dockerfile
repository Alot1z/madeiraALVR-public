# TrollStore packaging builder: the storytold iOS toolchain plus ldid.
#
# The base image already has clang 21, LLVM 18's ld64.lld, the public
# iPhoneOS 16.5 SDK and the Rust aarch64-apple-ios target (see
# storytold/ios/builder/Dockerfile). It has no Apple signing tool, so this image
# adds ProcursusTeam/ldid, which writes ad-hoc CodeDirectories and embedded
# entitlements on Linux.
#
# Build:
#   docker build -t madeira-trollstore-builder:local builder/
#
# ldid is pinned by commit so a rebuild produces the same signer.
ARG BASE=storytold-ios-builder:local
FROM ${BASE}

ARG LDID_COMMIT=af86971ae72ec3ed3d0a699107c4e882324c941b

USER root
ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      git \
      make \
      g++ \
      python3 \
      libplist-dev \
      libssl-dev \
 && rm -rf /var/lib/apt/lists/* \
 && git init /tmp/ldid \
 && cd /tmp/ldid \
 && git remote add origin https://github.com/ProcursusTeam/ldid.git \
 && git fetch --depth 1 origin "${LDID_COMMIT}" \
 && git checkout --detach FETCH_HEAD \
 && test "$(git rev-parse HEAD)" = "${LDID_COMMIT}" \
 && make -j"$(nproc)" \
 && install -m 0755 ldid /usr/local/bin/ldid \
 && ln -sf /usr/local/bin/ldid /usr/local/bin/ldid2 \
 && cd / && rm -rf /tmp/ldid

RUN ldid -h 2>&1 | head -1 \
 && test -n "${IOS_SDK}" \
 && test -f "${IOS_SDK}/usr/lib/libSystem.tbd"

LABEL org.storytold.ldid.commit="${LDID_COMMIT}" \
      org.storytold.base="storytold-ios-builder:local" \
      org.storytold.purpose="TrollStore IPA build and fakesign"

WORKDIR /work
CMD ["/bin/bash"]
