# Build and test image for the Linux host: Swift 6.4.3 on Ubuntu 24.04 with WebKitGTK 6.0 (GTK 4) and a
# virtual display (Xvfb) for page tests. Local: Scripts/linux/run.sh (Apple container); CI uses the same file.
FROM swift:6.4.3-noble
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        libwebkitgtk-6.0-dev xvfb xauth dbus-x11 fonts-dejavu-core \
    && rm -rf /var/lib/apt/lists/*
