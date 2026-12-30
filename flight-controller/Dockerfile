# FLIGHT CONTROL UNIT CONTAINER (shared by full and lite mode)
#
# Stage 1 compiles the pinned ArduCopter SITL binary; stage 2 ships only that
# binary plus Tools/autotest and the ArduCopter vehicle dir (what
# sim_vehicle.py --no-rebuild needs). The
# source tree, submodules and toolchain never reach the final image.

# Pinned ArduPilot commit: tip of the Copter-4.4 branch that every published
# DVD image to date was built from. Change deliberately — the vulnerable
# behaviour of the lab depends on this firmware.
#
# To build modified firmware, push the change to an ArduPilot fork and point
# both args at it (no Dockerfile edit needed), e.g.
#   docker build -f flight-controller/Dockerfile \
#     --build-arg ARDUPILOT_REPO=https://github.com/<you>/ardupilot.git \
#     --build-arg ARDUPILOT_REF=<commit> .
ARG ARDUPILOT_REPO=https://github.com/ArduPilot/ardupilot.git
ARG ARDUPILOT_REF=865cffa5f2a850f892ab43def2d4ad21b8a9adca

FROM ubuntu:22.04 AS sitl-build
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates git g++ make python3 python3-pip python3-dev python-is-python3 \
    && rm -rf /var/lib/apt/lists/*
RUN pip3 install --no-cache-dir empy==3.3.4 future pexpect dronecan
WORKDIR /ardupilot
# Declared here, after the toolchain layers, so switching repo/commit reuses them.
ARG ARDUPILOT_REPO
ARG ARDUPILOT_REF
RUN git init -q && git remote add origin "$ARDUPILOT_REPO" \
    && git fetch -q --depth 1 origin "$ARDUPILOT_REF" && git checkout -q FETCH_HEAD \
    && git submodule update --init --recursive --depth 1 --jobs 8
RUN ./waf configure --board sitl && ./waf copter

FROM ubuntu:22.04

EXPOSE 5760 9003

ARG DEBIAN_FRONTEND=noninteractive
ARG USER_NAME=ardupilot

# Variables for simulator
ENV INSTANCE=0 LAT=42.3898 LON=-71.1476 ALT=14 DIR=270 \
    MODEL=gazebo-iris SPEEDUP=1 VEHICLE=ArduCopter

RUN apt-get update && apt-get install -y --no-install-recommends \
        sudo socat net-tools procps tzdata python3 python3-pip python-is-python3 \
    && rm -rf /var/lib/apt/lists/* \
    && pip3 install --no-cache-dir pymavlink==2.4.50 pexpect \
    && useradd -l -m -u 1000 -s /bin/bash ${USER_NAME} \
    && echo "${USER_NAME} ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/${USER_NAME} \
    && chmod 0440 /etc/sudoers.d/${USER_NAME}

WORKDIR /ardupilot
COPY --from=sitl-build --chown=1000:1000 /ardupilot/Tools/autotest Tools/autotest
COPY --from=sitl-build --chown=1000:1000 /ardupilot/ArduCopter ArduCopter
COPY --from=sitl-build --chown=1000:1000 /ardupilot/build/sitl/bin/arducopter build/sitl/bin/arducopter
COPY --chown=1000:1000 flight-controller/drone.parm drone.parm
COPY --chown=1000:1000 --chmod=755 flight-controller/init.sh mgmt/init.sh
COPY --chown=1000:1000 flight-controller/signing.py mgmt/signing.py
RUN sed -i 's/\r$//' mgmt/init.sh && chown 1000:1000 /ardupilot

ENV USER=${USER_NAME}
USER ${USER_NAME}

ENTRYPOINT ["mgmt/init.sh"]
