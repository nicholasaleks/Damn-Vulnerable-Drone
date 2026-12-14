# COMPANION COMPUTER CONTAINER — Ubuntu 22.04 + ROS 2 Humble (full and lite mode)
#
# DDS discovery is peer-to-peer with an explicit unicast peers list
# (see /etc/cyclonedds.xml and the ROS_DOMAIN_ID env var).
FROM ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive

EXPOSE 3000 5000 22

# ---------------------------------------------------------------------------
# Base OS packages. This box is an attack target: the ops tools an intruder
# would expect (nmap, git, curl, wget, socat, ssh, nano...) stay on purpose;
# compilers and -dev headers do not.
# ---------------------------------------------------------------------------
RUN apt-get update && apt-get install -y --no-install-recommends \
        curl wget ca-certificates gnupg lsb-release sudo nano less git nmap socat \
        iproute2 net-tools iputils-ping procps kmod \
        hostapd dnsmasq isc-dhcp-server wpasupplicant openssh-server \
        python3 python3-pip \
    && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# ROS 2 Humble (on ubuntu-jammy)
# ---------------------------------------------------------------------------
RUN curl -sSL https://raw.githubusercontent.com/ros/rosdistro/master/ros.key \
        -o /usr/share/keyrings/ros-archive-keyring.gpg && \
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/ros-archive-keyring.gpg] http://packages.ros.org/ros2/ubuntu jammy main" \
        > /etc/apt/sources.list.d/ros2.list && \
    apt update -y && apt install -y --no-install-recommends \
        ros-humble-ros-base \
        ros-humble-cv-bridge \
        ros-humble-image-transport \
        ros-humble-vision-opencv \
        ros-humble-rmw-cyclonedds-cpp \
    && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# mavros — ROS 2 <-> MAVLink bridge (APM/ArduPilot profile)
#
# Connects to a dedicated mavlink-router endpoint (14560), so it never
# contends with the Flask pymavlink listener on 14540 and is idle until
# telemetry is started from the web UI.
#
# install_geographiclib_datasets.sh is REQUIRED: the global_position plugin
# aborts on launch without the GeographicLib geoid datasets.
#
# ros2-testing is enabled for this step only: the 2026-09 main-repo sync
# dropped ros-humble-mavros / -extras (amd64 and arm64; only -msgs remained),
# while testing carries 2.16.0. Drop it once main has mavros again.
# ---------------------------------------------------------------------------
RUN echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/ros-archive-keyring.gpg] http://packages.ros.org/ros2-testing/ubuntu jammy main" \
        > /etc/apt/sources.list.d/ros2-testing.list \
    && apt update -y && apt install -y \
        ros-humble-mavros ros-humble-mavros-msgs ros-humble-mavros-extras \
    && /opt/ros/humble/lib/mavros/install_geographiclib_datasets.sh \
    && rm /etc/apt/sources.list.d/ros2-testing.list \
    && rm -rf /var/lib/apt/lists/*

RUN apt update -y && apt install -y \
        gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-plugins-bad \
        gstreamer1.0-plugins-ugly gstreamer1.0-tools gstreamer1.0-rtsp \
        python3-gi python3-gst-1.0 gir1.2-gst-rtsp-server-1.0 \
    && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# mavlink-router
# ---------------------------------------------------------------------------
RUN wget -q "https://github.com/mavlink-router/mavlink-router/releases/download/v4/mavlink-routerd-glibc-$(uname -m)" \
        -O /usr/bin/mavlink-routerd \
    && chmod +x /usr/bin/mavlink-routerd \
    && mkdir -p /etc/mavlink-router /var/log/mavlink-router /logs

# ---------------------------------------------------------------------------
# Python: MAVLink tooling + Flask web interface
#
# MAVProxy is pinned to 1.8.74 (see ground-control-station/Dockerfile).
# numpy is pinned to <2 because ros-humble-cv-bridge's native module is
# compiled against NumPy 1.x. OpenCV comes from apt (python3-opencv, pulled
# in by cv_bridge); a second pip copy is not needed.
# ---------------------------------------------------------------------------
RUN pip3 install --no-cache-dir "numpy<2" future pymavlink==2.4.50 MAVProxy==1.8.74 \
        flask docker flask-cors Flask-SQLAlchemy flask-socketio Flask-Login \
        flask-sock simple-websocket

# ---------------------------------------------------------------------------
# Config files
# ---------------------------------------------------------------------------
COPY companion-computer/conf/cyclonedds.xml /etc/cyclonedds.xml
ENV RMW_IMPLEMENTATION=rmw_cyclonedds_cpp \
    CYCLONEDDS_URI=file:///etc/cyclonedds.xml \
    ROS_DOMAIN_ID=42

# Source ROS 2 for interactive shells (helpful for attackers and operators
# who shell in)
RUN echo "source /opt/ros/humble/setup.bash" >> ~/.bashrc

COPY companion-computer/conf/dhcpd.conf /etc/dhcp/dhcpd.conf
COPY companion-computer/conf/dnsmasq.conf /etc/dnsmasq.conf
COPY companion-computer/conf/isc-dhcp-server /etc/default/isc-dhcp-server
COPY companion-computer/conf/mavlink-router.conf /etc/mavlink-router/main.conf
# mavros MAVLink-identity overrides (see the file's header for the sysid rationale)
COPY companion-computer/conf/mavros/apm_config.yaml /etc/mavros/apm_config.yaml
COPY companion-computer/conf/sshd_config /etc/ssh/sshd_config

# ---------------------------------------------------------------------------
# SSH: intentionally weak credentials (admin/root : cyberdrone)
# ---------------------------------------------------------------------------
RUN useradd -m admin && echo "admin:cyberdrone" | chpasswd && adduser admin sudo \
    && mkdir -p /var/run/sshd /home/admin/.ssh && chmod 700 /home/admin/.ssh \
    && echo 'root:cyberdrone' | chpasswd \
    && ssh-keygen -A

COPY companion-computer/interface /interface
COPY --chmod=755 companion-computer/start-companion.sh /start-companion.sh
RUN printf '#!/bin/bash\n/usr/sbin/sshd &\n/start-companion.sh\n' > /start.sh && chmod +x /start.sh

WORKDIR /
CMD ["/start.sh"]
