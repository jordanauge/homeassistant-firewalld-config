# Zone Configuration Guide

Understanding and configuring firewalld zones for Docker environments.

## What Are Zones?

firewalld **zones** are logical security boundaries that group network interfaces or IP sources and apply consistent firewall policies.

**Think of zones as security checkpoints** - traffic must pass through the appropriate zone based on source interface or IP address.

## Zone Basics

### Key Concepts

1. **Default target**: What happens to traffic not explicitly allowed (`ACCEPT`, `REJECT`, `DROP`, `default`)
2. **Sources**: IP addresses/ranges assigned to zone
3. **Interfaces**: Network interfaces assigned to zone
4. **Services**: Predefined service definitions (SSH, HTTP, etc.)
5. **Ports**: Individual port/protocol combinations

### Priority

Zones are evaluated in this order:

1. **Source-based zones** (most specific) - IP address matches
2. **Interface-based zones** - Network interface matches  
3. **Default zone** - Fallback for unmatched traffic

## Zones in This Configuration

### 1. Public Zone (Internet-facing)

**Purpose**: Internet and untrusted networks

**File**: `zones/public.xml`

```xml
<?xml version="1.0" encoding="utf-8"?>
<zone>
  <short>Public</short>
  <description>For use in public areas. Only selected incoming connections are accepted.</description>
  
  <!-- Essential services -->
  <service name="ssh"/>
  <service name="dhcpv6-client"/>
  
  <!-- HTTPS for reverse proxy (if used) -->
  <port port="443" protocol="tcp"/>
  
  <!-- Rate limiting on SSH -->
  <rule family="ipv4">
    <service name="ssh"/>
    <accept>
      <limit value="3/m"/>
    </accept>
  </rule>
  
  <forward/>
</zone>
```

**Characteristics**:
- **Target**: `default` (firewalld decides based on rules)
- **Interface**: `eth0` (or your main network interface)
- **Services**: SSH (rate-limited), DHCPv6, HTTPS (optional)

**Use case**: Your server's main network interface

### 2. Docker Zone (Container network)

**Purpose**: Docker bridge network security

**File**: `zones/docker.xml`

```xml
<?xml version="1.0" encoding="utf-8"?>
<zone version="1.0" target="DROP">
  <short>docker</short>
  <description>Secure zone for docker bridge network interfaces with explicit allow rules</description>
  <interface name="docker0"/>
  <interface name="hassio"/>
  
  <!-- Allow DNS for container name resolution -->
  <service name="dns"/>
  
  <!-- Allow established connections -->
  <rule family="ipv4">
    <accept>
      <limit value="50/s"/>
    </accept>
  </rule>
  
  <!-- Allow inter-container communication only for same subnet -->
  <rule family="ipv4">
    <source address="172.30.32.0/23"/>
    <destination address="172.30.32.0/23"/>
    <accept/>
  </rule>
  
  <forward/>
</zone>
```

**Characteristics**:
- **Target**: `DROP` (block everything by default)
- **Interfaces**: `docker0`, `hassio` (Docker bridge interfaces)
- **Services**: DNS only
- **Rules**: Same-subnet communication allowed

**Use case**: Docker bridge network isolation

### 3. Trusted Zone (Full access)

**Purpose**: Fully trusted devices and users

**File**: `zones/trusted.xml`

```xml
<?xml version="1.0" encoding="utf-8"?>
<zone target="ACCEPT">
  <short>Trusted</short>
  <description>Trusted home network zone for authorized users and devices</description>
  
  <!-- Add trusted device IPs or ranges here -->
  <!-- Example: <source address="192.168.1.100"/> -->
  
  <forward/>
</zone>
```

**Characteristics**:
- **Target**: `ACCEPT` (allow everything)
- **Sources**: Specific IP addresses (you add these)
- **No services/ports needed**: Everything allowed

**Use case**: Your personal devices, management workstation

## Default Zones (Not Used)

firewalld includes other zones. We don't use them:

| Zone | Default Target | Why Not Used |
|------|----------------|--------------|
| `internal` | `default` | Redundant with `public` + source filtering |
| `dmz` | `default` | Not needed for home lab |
| `work` | `default` | Same as `internal` |
| `home` | `default` | Same as `internal` |
| `block` | `REJECT` | Use `trusted` + `public` instead |
| `drop` | `DROP` | Use `docker` zone instead |

**Recommendation**: Delete or ignore these zones for simplicity.

## Configuration Examples

### Example 1: Basic Home Setup

```bash
# Main interface: public zone (internet)
sudo firewall-cmd --zone=public --change-interface=eth0

# Docker: docker zone (isolated)
sudo firewall-cmd --zone=docker --change-interface=docker0
sudo firewall-cmd --zone=docker --change-interface=hassio

# Your laptop: trusted zone
sudo firewall-cmd --zone=trusted --add-source=192.168.1.100/32

# Make permanent
sudo firewall-cmd --runtime-to-permanent
```

### Example 2: Multiple Trusted Devices

Edit `zones/trusted.xml`:

```xml
<zone target="ACCEPT">
  <short>Trusted</short>
  <description>Trusted home network zone for authorized users and devices</description>
  
  <!-- Your laptop -->
  <source address="192.168.1.100"/>
  
  <!-- Your phone -->
  <source address="192.168.1.101"/>
  
  <!-- Your tablet -->
  <source address="192.168.1.102"/>
  
  <!-- VPN clients -->
  <source address="10.8.0.0/24"/>
  
  <forward/>
</zone>
```

### Example 3: Segmented Network

```bash
# DMZ subnet (if you have one)
sudo firewall-cmd --new-zone=dmz --permanent
sudo firewall-cmd --zone=dmz --add-source=192.168.10.0/24 --permanent
sudo firewall-cmd --zone=dmz --add-port=80/tcp --permanent
sudo firewall-cmd --zone=dmz --add-port=443/tcp --permanent
```

## Zone Assignment Strategies

### By Interface (Simple)

Assign zones based on network interfaces:

```bash
sudo firewall-cmd --zone=public --change-interface=eth0
sudo firewall-cmd --zone=docker --change-interface=docker0
```

**Pros**: Simple, automatic
**Cons**: All traffic from interface treated equally

### By Source IP (Granular)

Assign zones based on source addresses:

```bash
# Local network: public zone with restrictions
# (Specific IPs: trusted zone with full access)
sudo firewall-cmd --zone=trusted --add-source=192.168.1.100/32
```

**Pros**: Fine-grained control
**Cons**: Must maintain IP list

### Hybrid (Recommended)

- **Interfaces** for network-level separation (eth0, docker0)
- **Source IPs** for user-level permissions (trusted devices)

## Common Scenarios

### Scenario 1: Add Your Device to Trusted Zone

```bash
# Find your IP
ip addr show

# Add to trusted zone
sudo firewall-cmd --zone=trusted --add-source=YOUR_IP/32
sudo firewall-cmd --runtime-to-permanent
```

### Scenario 2: Remove Device from Trusted Zone

```bash
sudo firewall-cmd --zone=trusted --remove-source=192.168.1.100/32
sudo firewall-cmd --runtime-to-permanent
```

### Scenario 3: Temporary Access for Guest

```bash
# Add for 1 hour
sudo firewall-cmd --zone=trusted --add-source=192.168.1.200/32 --timeout=3600
```

### Scenario 4: VPN Access

```bash
# Add VPN subnet to trusted
sudo firewall-cmd --zone=trusted --add-source=10.8.0.0/24
sudo firewall-cmd --runtime-to-permanent
```

## Zone Verification

### List All Zones

```bash
sudo firewall-cmd --list-all-zones
```

### Check Specific Zone

```bash
sudo firewall-cmd --zone=public --list-all
```

### See Active Zones

```bash
sudo firewall-cmd --get-active-zones
```

### Check Default Zone

```bash
sudo firewall-cmd --get-default-zone
```

## Troubleshooting Zones

### Issue: Traffic Not Matching Expected Zone

**Diagnosis**:

```bash
# Check which zone is handling your IP
sudo firewall-cmd --get-zone-of-source=YOUR_IP

# Check which zone is handling your interface
sudo firewall-cmd --get-zone-of-interface=eth0
```

**Solution**: Adjust source/interface assignment.

### Issue: Trusted Device Still Blocked

**Check zone priority**:

```bash
# Source-based zones override interface-based
sudo firewall-cmd --zone=trusted --list-sources
```

If your IP is in both `trusted` (source) and `public` (interface), `trusted` wins.

### Issue: Docker Containers Can't Resolve DNS

**Check docker zone**:

```bash
sudo firewall-cmd --zone=docker --list-services
```

Should include `dns`. If not:

```bash
sudo firewall-cmd --zone=docker --add-service=dns
sudo firewall-cmd --runtime-to-permanent
```

## Best Practices

1. **Start with public zone** for main interface
2. **Add trusted sources gradually** - Don't trust entire subnet initially
3. **Use specific IPs** (`/32`) for trusted devices when possible
4. **Review quarterly** - Remove inactive devices from trusted zone
5. **Document changes** - Comment zones with purpose

## Zone Configuration Files

Zones are stored in:

- **System zones**: `/usr/lib/firewalld/zones/` (don't modify)
- **Custom zones**: `/etc/firewalld/zones/` (your changes)

Custom zones override system zones (same name).

## See Also

- [Security Model](SECURITY.md) - Understanding the overall security architecture
- [Adding Services](SERVICES.md) - Exposing services through zones
- [Installation Guide](INSTALLATION.md) - Initial zone setup
- [Troubleshooting](TROUBLESHOOTING.md) - Common zone issues
