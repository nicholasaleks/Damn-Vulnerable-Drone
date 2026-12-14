# SIMULATOR CONTAINER — Gazebo Classic 11 + ROS 2 Foxy on Ubuntu 20.04
#
# This is the ONE container in the lab on ROS 2 Foxy instead of Humble:
# OSRF dropped Gazebo Classic 11 binaries from its Jammy channel post-EOL,
# while Focal still has working multi-arch gazebo11 packages. Foxy is the
# Tier-1 ROS 2 release for Focal. Cyclone DDS with a shared ROS_DOMAIN_ID=42
# bridges it to the companion's Humble nodes (the message types we use are
# wire-compatible), so attackers see a single ROS 2 graph.
#
# ArduPilot SITL talks to Gazebo over libArduPilotPlugin's UDP channel, not ROS.
#
# Stages: `base` = runtime packages, `build` = compiles the ArduPilot Gazebo
# plugin and gzweb, final = base + build artifacts only.

FROM ubuntu:20.04 AS base

ENV DEBIAN_FRONTEND=noninteractive PYTHONUNBUFFERED=1

# Gazebo Classic 11 (OSRF focal channel) + ROS 2 Foxy. ros-foxy-gazebo-ros-pkgs
# hard-depends on libgazebo11-dev, whose MPI chain needs *a* Fortran compiler:
# naming gfortran stops apt from choosing LLVM flang-18 (~1 GB).
RUN apt-get update && apt-get install -y --no-install-recommends \
        lsb-release wget curl gnupg2 ca-certificates \
    && wget -q https://packages.osrfoundation.org/gazebo.gpg \
        -O /usr/share/keyrings/pkgs-osrf-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/pkgs-osrf-archive-keyring.gpg] http://packages.osrfoundation.org/gazebo/ubuntu-stable focal main" \
        > /etc/apt/sources.list.d/gazebo-stable.list \
    && curl -sSL https://raw.githubusercontent.com/ros/rosdistro/master/ros.key \
        -o /usr/share/keyrings/ros-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/ros-archive-keyring.gpg] http://packages.ros.org/ros2/ubuntu focal main" \
        > /etc/apt/sources.list.d/ros2.list \
    && apt-get update && apt-get install -y --no-install-recommends \
        gazebo11 libgazebo11-dev gfortran \
        ros-foxy-ros-base ros-foxy-gazebo-ros-pkgs ros-foxy-image-transport \
        ros-foxy-rmw-cyclonedds-cpp \
        nodejs libjansson4 libtinyxml2.6.2v5 \
        python3 python3-pip xvfb net-tools nano \
    && rm -rf /var/lib/apt/lists/*

# GAZEBO_SUPPRESS_EOL_WARNING=1 silences the Gazebo Classic end-of-life
# ASCII banner gzserver prints on every start.
ENV GAZEBO_MODEL_PATH=/Simulator/ardupilot_gazebo/models:/usr/share/gazebo-11/models \
    GAZEBO_RESOURCE_PATH=/Simulator/ardupilot_gazebo/worlds:/usr/share/gazebo-11 \
    GAZEBO_PLUGIN_PATH=/Simulator/ardupilot_gazebo/build:/usr/lib/aarch64-linux-gnu/gazebo-11/plugins:/usr/lib/x86_64-linux-gnu/gazebo-11/plugins:/opt/ros/foxy/lib \
    GAZEBO_MODEL_DATABASE_URI='' \
    GAZEBO_SUPPRESS_EOL_WARNING=1

# ---------------------------------------------------------------------------
FROM base AS build

RUN apt-get update && apt-get install -y --no-install-recommends \
        git cmake build-essential npm python2 imagemagick \
        rapidjson-dev libjansson-dev libboost-dev libtinyxml-dev \
    && rm -rf /var/lib/apt/lists/* \
    # gzweb's model scripts and node-gyp expect `python` = Python 2. Without
    # it deploy fails and the world renders as wireframe-on-grid in gzweb.
    && ln -s /usr/bin/python2.7 /usr/bin/python

WORKDIR /Simulator

# ArduPilot Gazebo plugin (DVD fork, pinned)
ARG ARDUPILOT_GAZEBO_REF=c292fac5d814fc6ab44f2eba740efc98e370f924
RUN git init -q ardupilot_gazebo && cd ardupilot_gazebo \
    && git fetch -q --depth 1 https://github.com/nicholasaleks/ardupilot_gazebo.git "$ARDUPILOT_GAZEBO_REF" \
    && git checkout -q FETCH_HEAD
COPY simulator/assets/models ardupilot_gazebo/models
COPY simulator/assets/worlds ardupilot_gazebo/worlds
RUN mkdir ardupilot_gazebo/build && cd ardupilot_gazebo/build && cmake .. && make -j4

# gzweb: web client bundle, gzbridge node addon, browser-ready models
COPY simulator/gzweb gzweb
# Strip CRLF from text files only (grep -I skips binaries): a blanket
# sed over every file deletes the 0x0D in PNG signatures and breaks the icons.
RUN cd gzweb && { grep -rlIZ "$(printf '\r')" . | xargs -0r sed -i 's/\r$//'; } \
    && . /usr/share/gazebo/setup.sh && npm run deploy \
    && npm prune --production

# ---------------------------------------------------------------------------
FROM base

EXPOSE 8000 8080 9002

WORKDIR /Simulator

COPY --from=build /Simulator/ardupilot_gazebo/models ardupilot_gazebo/models
COPY --from=build /Simulator/ardupilot_gazebo/worlds ardupilot_gazebo/worlds
COPY --from=build /Simulator/ardupilot_gazebo/build/*.so ardupilot_gazebo/build/
COPY --from=build /Simulator/gzweb/http gzweb/http
COPY --from=build /Simulator/gzweb/node_modules gzweb/node_modules
COPY --from=build /Simulator/gzweb/gzbridge/server.js gzweb/gzbridge/server.js
COPY --from=build /Simulator/gzweb/gzbridge/build/Debug/gzbridge.node gzweb/gzbridge/build/Debug/gzbridge.node

# DDS config — explicit unicast peers (no multicast over Docker bridge)
COPY simulator/conf/cyclonedds.xml /etc/cyclonedds.xml
ENV RMW_IMPLEMENTATION=rmw_cyclonedds_cpp \
    CYCLONEDDS_URI=file:///etc/cyclonedds.xml \
    ROS_DOMAIN_ID=42 \
    DISPLAY=:100

# DVD mgmt web app
RUN pip3 install --no-cache-dir \
        Flask flask-cors Flask-SQLAlchemy requests flask-sock \
        "python-socketio[client]==5.11.2" docker
COPY simulator/mgmt /Simulator/mgmt
RUN rm -rf /Simulator/mgmt/instance/stages.db

COPY simulator/damn-vulnerable-drone.launch.py /Simulator/damn-vulnerable-drone.launch.py

# The grep drops two harmless startup messages: an sdformat 9 warning from
# iris_with_ardupilot's nested <include>s, and Gazebo's one-off pose-queue
# warning (it publishes before gzweb connects). All other output passes.
# The sed ends every line with an ANSI reset: Gazebo leaves each message's
# color open until its next message, which tinted the following lines from
# the other containers in `docker compose logs`.
# stdbuf makes Gazebo (which inherits it) flush each line: on a pipe its
# [Msg] lines otherwise sat in a buffer until a later warning pushed them out.
CMD rm -rf /tmp/.X100-lock; \
    Xvfb :100 -screen 0 1600x1200x16 & \
    bash -c "source /opt/ros/foxy/setup.bash && \
             stdbuf -oL ros2 launch /Simulator/damn-vulnerable-drone.launch.py 2>&1 \
                 | grep --line-buffered -vF -e 'XML Attribute[version] in element[sdf]' -e 'Queue limit reached for topic' \
                 | sed -u 's/$/\x1b[0m/' & \
             cd /Simulator/gzweb/gzbridge && sleep 15 && node server.js > /dev/null 2>&1 & \
             cd /Simulator/mgmt && sleep 15 && python3 app.py"
