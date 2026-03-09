# Croatia Airlines Stock Manager - Hackathon Template

A Flutter app with Couchbase Lite P2P sync for managing airline stock inventory. This template runs directly on your machine without containers.

## Prerequisites

- [Flutter SDK](https://docs.flutter.dev/get-started/install) (3.6.0+)
- [Couchbase Server](https://www.couchbase.com/downloads) (7.x, Community or Enterprise)
- [Couchbase Sync Gateway](https://www.couchbase.com/downloads) (3.x)
- Xcode (for iOS) and/or Android Studio (for Android)

## Quick Start

### 1. Install Flutter dependencies

```bash
flutter pub get
```

### 2. Set up Couchbase Server

1. Download and install [Couchbase Server](https://www.couchbase.com/downloads) locally
2. Open the admin console at http://localhost:8091
3. Set up a new cluster with these settings:
   - Username: `asdf`
   - Password: `asdfasdf`
4. Create a bucket called `main` with 100MB RAM quota

### 3. Set up Sync Gateway

1. Download [Sync Gateway](https://www.couchbase.com/downloads) for your OS
2. Copy the provided config file:
   ```bash
   cp setup/sync-gateway-config.json /path/to/sync-gateway/
   ```
3. Start Sync Gateway:
   ```bash
   /path/to/sync_gateway setup/sync-gateway-config.json
   ```
4. Create the database (once Sync Gateway is running):
   ```bash
   curl -X PUT http://localhost:4985/main/ \
     -H "Content-Type: application/json" \
     -d @setup/database.json
   ```

### 4. Configure the app

Edit `lib/main.dart` and update the configuration constants at the top:

```dart
const String syncGatewayHost = 'YOUR_LOCAL_IP';  // e.g., 192.168.1.100
const int syncGatewayPort = 4984;
const String syncGatewayDatabase = 'main';
```

Find your local IP:
```bash
# macOS
ipconfig getifaddr en0

# Linux
hostname -I | awk '{print $1}'

# Windows
ipconfig
```

### 5. Run the app

```bash
# iOS Simulator
flutter run -d iphone

# Android Emulator
flutter run -d emulator

# Web (limited - no P2P support)
flutter run -d chrome
```

## Project Structure

```
templatehackathon/
├── lib/
│   └── main.dart              # App code (UI + logic)
├── packages/
│   └── couchbase_lite_p2p/    # Native plugin for Couchbase Lite + P2P
├── setup/
│   ├── sync-gateway-config.json  # Sync Gateway config
│   └── database.json             # Database setup for Sync Gateway
├── android/                   # Android platform files
├── ios/                       # iOS platform files
└── pubspec.yaml               # Flutter dependencies
```

## Features

- Real-time stock inventory management
- Peer-to-peer sync between devices (Bluetooth/WiFi)
- Sync Gateway replication to central Couchbase Server
- Category filtering and search
- Low stock / critical stock alerts

## Notes

- The Android emulator automatically maps `10.0.2.2` to your host machine's localhost
- For iOS simulator, use your machine's actual local IP address
- P2P features (Bluetooth/WiFi) only work on physical devices, not simulators
- The app works offline with local Couchbase Lite storage; sync is optional
