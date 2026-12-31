###############################################################################
#  Ground-Control-Station  + QGroundControl (Ubuntu 24.04 / glibc 2.39)
###############################################################################
# Builds the asterix_decoder wheel (sdist only) so MAVProxy's asterix module
# loads without shipping a compiler in the final image.
FROM ubuntu:24.04 AS asterix-wheel
RUN apt-get update && apt-get install -y --no-install-recommends \
        python3-pip python3-dev g++ libexpat1-dev \
    && pip3 wheel --no-cache-dir --wheel-dir /wheels asterix_decoder==0.7.11

FROM ubuntu:24.04

# ─────────────────────────────────────────────────────────────────────────────
# 1. Environment
# ─────────────────────────────────────────────────────────────────────────────
ENV DEBIAN_FRONTEND=noninteractive \
    LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 LANGUAGE=en_US:en \
    PIP_BREAK_SYSTEM_PACKAGES=1

SHELL ["/bin/bash", "-euxo", "pipefail", "-c"]

# ─────────────────────────────────────────────────────────────────────────────
# 2. Base system  (one layer)
# ─────────────────────────────────────────────────────────────────────────────
# Versions are pinned on purpose: MAVProxy 1.8.74 is the last release with the
# asterix pickle RCE and the unguarded MAVFTP gap loop (see infected-drones
# MAVPROXY-01/02). Do not bump to "latest" without re-checking those.
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        locales libxcb-cursor0 fuse libfuse2 \
        gstreamer1.0-gl gstreamer1.0-libav \
        gstreamer1.0-plugins-good gstreamer1.0-plugins-bad \
        gstreamer1.0-plugins-base gstreamer1.0-plugins-ugly \
        libgl1-mesa-dri libgl1 libglx-mesa0 libegl1 mesa-utils libsdl2-2.0-0 libwebpdemux2 \
        xvfb x11-xserver-utils x11-apps xauth \
        ca-certificates curl wget iproute2 net-tools nano less lsof lsb-release \
        openssh-client git \
        python3 python3-pip expect \
        wpasupplicant isc-dhcp-client iputils-ping && \
    sed -Ei 's/^# *en_US\.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen && \
    locale-gen && \
    rm -rf /var/lib/apt/lists/*
RUN --mount=from=asterix-wheel,source=/wheels,target=/wheels \
    pip3 install --no-cache-dir future pymavlink==2.4.50 MAVProxy==1.8.74 \
        pillow mavsdk==4.0.0 /wheels/*.whl

# ─────────────────────────────────────────────────────────────────────────────
# 3. Non-root operator user  (gcs)  +  groups
# ─────────────────────────────────────────────────────────────────────────────
RUN if ! id -u gcs &>/dev/null; then \
        useradd -ms /bin/bash gcs; \
    fi && \
    for grp in dialout fuse; do \
        getent group "$grp" >/dev/null || groupadd -r "$grp"; \
        usermod -aG "$grp" gcs; \
    done

# ─────────────────────────────────────────────────────────────────────────────
# 4. Ground-Control-Station assets
# ─────────────────────────────────────────────────────────────────────────────
COPY ground-control-station/stages/   /opt/gcs/stages/
COPY ground-control-station/missions  /opt/gcs/missions/
COPY ground-control-station/init      /init
RUN chmod +x /init
COPY ground-control-station/mavproxy_rcvbuf.py /usr/local/lib/python3.12/dist-packages/MAVProxy/modules/

# Wireless configurations
COPY ground-control-station/conf/wpa_supplicant_open.conf /etc/wpa_supplicant/wpa_supplicant_open.conf
COPY ground-control-station/conf/wpa_supplicant_wep.conf  /etc/wpa_supplicant/wpa_supplicant_wep.conf
COPY ground-control-station/conf/wpa_supplicant_wpa2.conf /etc/wpa_supplicant/wpa_supplicant_wpa2.conf

# Entrypoint
COPY ground-control-station/entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

# ─────────────────────────────────────────────────────────────────────────────
# 5. QGroundControl v5.1.4  (amd64 / arm64)
#    Pinned release, not the floating nightly: v5.1.4 is inside the affected
#    range of infected-drones QGC-01..04. Checksums from the GitHub release.
# ─────────────────────────────────────────────────────────────────────────────
ARG QGC_VERSION=v5.1.4
ARG ARCH
RUN ARCH="${ARCH:-$(dpkg --print-architecture)}"; \
    case "$ARCH" in \
        amd64) F=QGroundControl-x86_64.AppImage;  SHA=1c4ac089abfaac6c6fcd75c7b477ea18da1bc3592cddca5ab1a19c1a13410e65 ;; \
        arm64) F=QGroundControl-aarch64.AppImage; SHA=901aa3d53648c483b1ed64f665cebce4eb3ac74ddd41eaaa56d151afa8dd15a7 ;; \
        *)     echo "Unsupported arch: $ARCH" >&2; exit 1 ;; \
    esac && \
    mkdir -p /home/gcs && \
    wget -q -O /home/gcs/QGroundControl.AppImage \
        "https://github.com/mavlink/qgroundcontrol/releases/download/${QGC_VERSION}/$F" && \
    echo "$SHA  /home/gcs/QGroundControl.AppImage" | sha256sum -c - && \
    chmod +x /home/gcs/QGroundControl.AppImage && \
    chown -R gcs:gcs /home/gcs

# ─────────────────────────────────────────────────────────────────────────────
# 6. Manual launcher (NOT an ENTRYPOINT)
# ─────────────────────────────────────────────────────────────────────────────
COPY --chown=gcs:gcs ground-control-station/launch_qgc.sh \
     /usr/local/bin/launch_qgc.sh
RUN chmod +x /usr/local/bin/launch_qgc.sh

# QGC settings: connect through MAVProxy instead of straight to the drone
COPY --chown=gcs:gcs ground-control-station/conf/QGroundControl.ini \
     /home/gcs/.config/QGroundControl/QGroundControl.ini

# ─────────────────────────────────────────────────────────────────────────────
# 7. Runtime
# ─────────────────────────────────────────────────────────────────────────────
USER root
ENTRYPOINT ["/entrypoint.sh"]
