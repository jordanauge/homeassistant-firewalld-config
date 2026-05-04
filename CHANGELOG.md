# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.1.0] - 2026-05-04

**Docker 24+ Compatibility & Runtime Robustness**

### 🐛 Bug Fixes

- **`firewalld/direct.xml`**: Added all Docker 24+ filter chain declarations
  (`DOCKER-FORWARD`, `DOCKER-BRIDGE`, `DOCKER-CT`, `DOCKER-ISOLATION-STAGE-1`,
  `DOCKER-ISOLATION-STAGE-2`, `DOCKER-USER`) and their FORWARD wiring rules.
  Without these, a `firewall-cmd --reload` or `systemctl restart firewalld`
  silently wipes the chains, preventing Docker from creating bridge networks
  or routing container traffic until the Docker daemon is restarted.

### ✨ New Features

- **`systemd/docker-after-firewalld.service`**: New systemd unit using
  `PartOf=firewalld.service` to automatically restart Docker whenever firewalld
  restarts at runtime. This restores per-bridge masquerade and routing rules
  that are not stored in `direct.xml` but added dynamically by the Docker daemon.
  Install with `systemctl enable --now docker-after-firewalld.service`.

### 📚 Documentation

- **`docs/INSTALLATION.md`**: Added Step 3b with complete instructions for
  installing `docker-after-firewalld.service` and an explanation of why both
  `direct.xml` chain declarations and the systemd hook are required together.
- **`docs/TROUBLESHOOTING.md`**: New section "Docker Networks Broken After
  firewalld Restart (Docker 24+)" with diagnosis steps, permanent fix, and
  immediate no-Docker-restart recovery commands.

### ⚠️ Breaking Change (sort of)

The `direct.xml` now wires `DOCKER-FORWARD` and `DOCKER-USER` into the `FORWARD`
chain at `priority="-1"`. This is safe and matches what Docker itself does, but if
you have a custom `FORWARD` chain ordering, review the priorities.

---

## [1.0.0] - 2025-10-15

**Initial Release** - Secure firewalld configuration for Docker containers with Home Assistant.

### 🎯 Core Features

- **NAT Table Interception**: Custom DOCKER-BLOCK chain intercepts traffic before Docker's automatic rules, enabling source IP filtering while maintaining Docker compatibility
- **Default-Deny Security Model**: Only explicitly whitelisted sources can access published Docker ports; all others are dropped
- **Order-Independent Startup**: Configuration works regardless of Docker/firewalld restart order (PREROUTING priority 0)
- **Zone-Based Access Control**: 3-zone architecture (public, docker, trusted) for flexible network segmentation
- **Dual Deployment Support**: Included templates for both HOME (behind NAT) and CLOUD (VPS/seedbox) scenarios

### 🔒 Security Features

- **Source IP Filtering**: Control which networks/IPs can access each service independently
- **Inter-Container Isolation**: Docker networks remain isolated by default; only published ports are accessible
- **IPv4 and IPv6 Support**: Full dual-stack configuration with consistent rules
- **Logging**: Unauthorized access attempts are logged for security monitoring
- **Template-Based Configuration**: No hardcoded personal information; uses placeholders requiring customization

### 📦 Service Library

- **30+ Pre-configured Services with Security Metadata**: Each service XML includes embedded metadata in comments:
  - **Categories**: critical, automation, monitoring, network, database, media, security, development, backup
  - **Security Analysis**: Use cases, risk assessment, authentication requirements, attack vectors
  - **Deployment Recommendations**: Separate guidance for HOME (trusted LAN) vs CLOUD (zero-trust) deployments
  - **Alternatives**: Alternative solutions and trade-offs documented for each service
  - **Never Expose Guidelines**: Clear warnings for services that should never be Internet-accessible

- **Core Services** (19): homeassistant, mqtt, zigbee2mqtt, nodered, esphome, grafana, influxdb, prometheus, duplicati, wireguard (VPN), ssh, mariadb, postgresql, nextcloud, frigate, zwave-js-ui, adguard, portainer, vscode

- **Media Services** (11): sonarr, radarr, prowlarr, transmission, ombi, flood, flexget, ttrss, doods, flaresolverr, postgresql-container

- **Minimal Default**: Only `homeassistant.xml` in `firewalld/services/` by default; all others in `firewall-manager/services/` as templates

- **Service Library Documentation**: Comprehensive README at `firewall-manager/services/README.md` with:
  - XML metadata structure specification
  - Security best practices by service type
  - Guide for adding new services
  - Template generator instructions

- **Ingress Recommendations**: Each service includes notes about Home Assistant Ingress availability for single sign-on access

### 📚 Documentation

- **Comprehensive README**: Installation guide, security model explanation, deployment types, customization instructions, troubleshooting
- **Security Documentation** (`docs/SECURITY.md`): Threat model, security guarantees, attack scenarios, best practices
- **Zone Documentation** (`docs/ZONES.md`): Zone concepts, configuration patterns, examples
- **Examples with README** (`examples/README.md`): Deployment templates (home/cloud), rate limiting examples, quick decision guide
- **Enhancement Roadmap** (`IDEAS.md`): Short-term and long-term feature plans with priority matrix

### 🛠️ Tools & Utilities

- **Firewall Manager Service Library**: 30+ service XMLs with embedded security metadata in `firewall-manager/services/`
  - Each XML includes: category, criticality level, security notes, use cases, deployment recommendations, alternatives
  - Comprehensive README documenting metadata structure and how to add new services
  - Manual copy workflow (current): Browse library → Review metadata → Copy to `/etc/firewalld/services/`
  - Web UI workflow (planned): Search services → Security analysis → One-click install → Template generator

- **Setup Wizard** (planned): Interactive configuration wizard for first-time setup
- **Security Dashboard** (planned): Real-time firewall status and rule visualization

### 🎨 Repository Structure

```
homeassistant-firewalld-config/
├── firewalld/              # Main configuration (copy to /etc/firewalld/)
│   ├── direct.xml          # NAT interception rules with placeholders
│   ├── services/           # DEFAULT: Only homeassistant.xml
│   ├── zones/              # 3 zone configurations
│   └── policies/           # Network policies
├── firewall-manager/       # 🆕 Service library & web UI
│   └── services/           # 📚 30+ service XMLs with security metadata
│       ├── README.md       # Metadata structure documentation
│       ├── homeassistant.xml, mqtt.xml, zigbee2mqtt.xml, nodered.xml
│       ├── esphome.xml, grafana.xml, influxdb.xml, prometheus.xml
│       ├── wireguard.xml (VPN), ssh.xml, mariadb.xml, postgresql.xml
│       ├── nextcloud.xml, frigate.xml, zwave-js-ui.xml, adguard.xml
│       ├── portainer.xml, vscode.xml, duplicati.xml
│       └── sonarr.xml, radarr.xml, prowlarr.xml, transmission.xml, etc.
├── examples/               # Deployment templates and advanced examples
│   ├── README.md           # Deployment decision guide
│   ├── zones/              # trusted-home.xml, trusted-cloud.xml
│   └── direct-with-home-assistant.xml (rate limiting example)
├── docs/                   # Additional documentation
│   ├── SECURITY.md
│   └── ZONES.md
└── README.md               # Main documentation with service library guide
```

### ⚙️ Configuration Highlights

- **Placeholder-Based**: All network ranges use `LOCAL_NETWORK/24`, `VPN_SUBNET/24` placeholders requiring customization
- **Deployment Templates**: Copy `examples/zones/trusted-home.xml` OR `trusted-cloud.xml` based on your environment
- **Single Installation Command**: `sudo cp -r firewalld/* /etc/firewalld/` to install
- **No Service Lock-in**: Only Home Assistant (port 8123) enabled by default; all other services optional

### 📋 Technical Specifications

- **firewalld Version**: 1.0+
- **Docker Compatibility**: 20.10+
- **Home Assistant**: OS, Container, and Supervised installations
- **License**: GNU General Public License v3.0 (GPLv3)

---

**Note:** This is a stable initial release. Future enhancements are tracked in `IDEAS.md`.

For installation instructions, see [README.md](README.md).  
For security considerations, see [docs/SECURITY.md](docs/SECURITY.md).

For detailed information about each release, see the [GitHub Releases](https://github.com/jordanauge/homeassistant-firewalld-config/releases) page.
