# Builds and tests the Linux app: native tools, an x86_64 cross toolchain and
# a small virtual desktop (Xvfb with Xfce) to try it on.
FROM --platform=linux/amd64 debian:bookworm-slim AS intel
RUN apt-get update && apt-get install -y --no-install-recommends libc6-dev libstdc++-12-dev \
    libgtk-4-dev libadwaita-1-dev libxdo-dev libpipewire-0.3-dev \
    libgbm-dev libegl-dev libwayland-dev libxcb1-dev libxcb-randr0-dev libxcb-res0-dev libdbus-1-dev \
    libx11-dev libxi-dev libxtst-dev && rm -rf /var/lib/apt/lists/* /usr/share/doc /usr/share/locale

FROM rust:1-bookworm
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential clang libclang-dev cmake nasm pkg-config file xdg-utils python3-pil \
    libgtk-4-dev libadwaita-1-dev libxdo-dev libpipewire-0.3-dev \
    libgbm-dev libegl-dev libwayland-dev libxcb1-dev libxcb-randr0-dev libxcb-res0-dev libdbus-1-dev \
    libx11-dev libxi-dev libxtst-dev xvfb xfwm4 xfconf xfdesktop4 xfce4-panel at-spi2-core xdotool x11-utils x11-apps x11-xserver-utils xterm xclip dbus-x11 gnome-keyring \
    tesseract-ocr fonts-inter fonts-dejavu fonts-noto-color-emoji ffmpeg rpm \
    && rm -rf /var/lib/apt/lists/*
RUN cargo install cargo-deb cargo-generate-rpm --locked
# An Intel PC's libraries, for the packages of 64-bit PCs from an ARM machine.
RUN rustup target add x86_64-unknown-linux-gnu && apt-get update && apt-get install -y --no-install-recommends \
    gcc-x86-64-linux-gnu g++-x86-64-linux-gnu librsvg2-bin && rm -rf /var/lib/apt/lists/*
COPY --from=intel / /intel
# Absolute links would point at this machine's own libraries.
RUN find /intel/usr/lib /intel/usr/lib64 -type l -lname '/*' | while read -r link; do \
    ln -sfr "/intel$(readlink "$link")" "$link"; done
ENV CARGO_TARGET_DIR=/target
WORKDIR /repo/apps/desktop/linux
