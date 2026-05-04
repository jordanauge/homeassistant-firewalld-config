# Configuration Examples

This folder contains template configurations and advanced examples for different deployment scenarios.

## Quick Start Templates

### Zone Templates

Choose the appropriate zone template based on your deployment type:

#### Home Deployment (Behind NAT Router)

```bash
cp zones/trusted-home.xml ../firewalld/zones/trusted.xml
nano ../firewalld/zones/trusted.xml  # Customize your local network range
```

**Use case:** Home Assistant running on local network (192.168.x.x, 10.x.x.x) behind residential router.

**Security model:**
- Local network devices are trusted
- Router provides first layer of firewall (NAT)
- Optional VPN for remote access

**What to customize:**
- Replace `LOCAL_NETWORK/24` with your actual network (e.g., `192.168.1.0/24`)
- Optionally add VPN subnet if you have one

---

#### Cloud Deployment (VPS/Seedbox)

```bash
cp zones/trusted-cloud.xml ../firewalld/zones/trusted.xml
nano ../firewalld/zones/trusted.xml  # Customize your VPN subnet
```

**Use case:** Home Assistant on cloud VPS or remote seedbox with public IP.

**Security model:**
- Zero-trust: No local network to trust
- VPN required for all access
- Optional emergency access IPs

**What to customize:**
- Set your VPN subnet (e.g., `10.8.0.0/24` for WireGuard)
- Optionally add specific emergency access IPs

---

## Advanced Examples

### Rate Limiting Configuration

**File:** `direct-with-home-assistant.xml`

**Purpose:** Shows how to add rate limiting to prevent brute-force attacks.

**Features:**
- Limits Home Assistant access to 20 requests per minute per IP
- Logs rate limit violations
- Drops excess connections

**Usage:** Reference this file when you want to add rate limiting to your services.

**Example rule:**
```xml
<!-- Set rate limit counter -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="100">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --set --name HA_LIMIT
</rule>

<!-- Drop if exceeds 20 requests in 60 seconds -->
<rule ipv="ipv4" table="nat" chain="DOCKER-BLOCK" priority="102">
  -s 192.168.1.0/24 -p tcp -m tcp --dport 8123 
  -m state --state NEW -m recent --update --seconds 60 --hitcount 20 --name HA_LIMIT 
  -j DROP
</rule>
```

---

## File Overview

| File | Type | Purpose | Copy to |
|------|------|---------|---------|
| `zones/trusted-home.xml` | Template | Home deployment configuration | `../firewalld/zones/trusted.xml` |
| `zones/trusted-cloud.xml` | Template | Cloud/VPS deployment configuration | `../firewalld/zones/trusted.xml` |
| `direct-with-home-assistant.xml` | Example | Advanced rate limiting example | Reference only |
| `services/home-assistant.xml` | Example | Service definition example | `../firewalld/services/` |

---

## Important Notes

### Template vs Active Configuration

- **Templates** (in `examples/`): Starting points that need customization
- **Active config** (in `firewalld/`): What gets installed to `/etc/firewalld/`

The `firewalld/zones/trusted.xml` file is intentionally minimal with comments only. You must copy and customize one of these templates.

### Security Warnings

⚠️ **Before copying any template:**

1. **Customize network ranges** - Don't use placeholder values like `LOCAL_NETWORK/24`
2. **Review trusted sources** - Only add IPs/networks you completely trust
3. **Test in safe environment** - Verify you won't lock yourself out
4. **Backup existing config** - Save your current `/etc/firewalld/` before changes

### After Copying a Template

```bash
# 1. Edit the copied file
nano ../firewalld/zones/trusted.xml

# 2. Replace placeholders with actual values
# - LOCAL_NETWORK/24 → 192.168.1.0/24 (your network)
# - VPN_SUBNET/24 → 10.8.0.0/24 (your VPN)

# 3. Validate syntax
sudo firewall-cmd --zone=trusted --list-all --permanent

# 4. Apply changes
sudo firewall-cmd --reload
```

---

## Creating Custom Examples

Feel free to add your own examples to this folder:

```bash
# Example: Custom service with GeoIP filtering
examples/direct-with-geoip-blocking.xml

# Example: Multi-VPN setup
examples/zones/trusted-multi-vpn.xml

# Example: Hybrid home+cloud
examples/zones/trusted-hybrid.xml
```

**Contribution guidelines:**
- Use descriptive filenames
- Include comments explaining purpose
- Document what needs customization
- Test before sharing

---

## Need Help?

- **Main documentation:** `../README.md`
- **Security guide:** `../docs/SECURITY.md`
- **Zone concepts:** `../docs/ZONES.md`
- **Troubleshooting:** See main README

---

## Quick Decision Guide

**Which template should I use?**

```
Where is your Home Assistant running?
│
├─ Home network (behind router) → Use zones/trusted-home.xml
│  └─ Have VPN? → Add VPN subnet to template
│
└─ Cloud VPS / Remote server → Use zones/trusted-cloud.xml
   ├─ Have VPN? → Use VPN subnet as primary access
   └─ No VPN? → Set up VPN first (WireGuard recommended)
```

**Do I need rate limiting?**

- ✅ YES if: Exposing Home Assistant to internet
- ✅ YES if: Paranoid about security (defense in depth)
- ❌ NO if: Only accessible from trusted local network
- ❌ NO if: Behind VPN (VPN provides rate limiting)

---

**Version:** 1.0.0  
**Last Updated:** October 2025
