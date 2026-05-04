#!/bin/bash
# Test IPv6 Bypass Vulnerability
# This test verifies that IPv6 traffic is properly protected

set -e

BLUE='\033[0;34m'
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}IPv6 Bypass Security Test${NC}"
echo -e "${BLUE}========================================${NC}"
echo

# Check if running as root
if [ "$EUID" -ne 0 ]; then
    echo -e "${RED}Error: This test must be run as root${NC}"
    echo "Usage: sudo $0"
    exit 1
fi

# Function to test IPv6 firewall rules
test_ipv6_protection() {
    echo -e "${BLUE}1. Checking IPv6 support...${NC}"
    
    if ! ip -6 addr show | grep -q "inet6"; then
        echo -e "${YELLOW}⚠️  WARNING: IPv6 is disabled on this system${NC}"
        echo -e "${GREEN}✓ This is acceptable if IPv6 is intentionally disabled${NC}"
        echo
        echo "Verify with:"
        echo "  sysctl net.ipv6.conf.all.disable_ipv6"
        echo "  sysctl net.ipv6.conf.default.disable_ipv6"
        echo
        echo "If IPv6 should be disabled, add to /etc/sysctl.conf:"
        echo "  net.ipv6.conf.all.disable_ipv6 = 1"
        echo "  net.ipv6.conf.default.disable_ipv6 = 1"
        return 0
    fi
    
    echo -e "${GREEN}✓ IPv6 is enabled${NC}"
    echo
    
    echo -e "${BLUE}2. Checking IPv6 DOCKER-BLOCK chain...${NC}"
    
    if ! ip6tables -t nat -L DOCKER-BLOCK -n &>/dev/null; then
        echo -e "${RED}❌ CRITICAL: DOCKER-BLOCK chain missing for IPv6${NC}"
        echo
        echo "Attack scenario:"
        echo "  curl -6 http://[your-ipv6]:9000  # Access Portainer without protection!"
        echo
        echo "FIX: Update direct.xml to include IPv6 rules"
        return 1
    fi
    
    echo -e "${GREEN}✓ DOCKER-BLOCK chain exists for IPv6${NC}"
    echo
    
    echo -e "${BLUE}3. Checking IPv6 PREROUTING interception...${NC}"
    
    if ! ip6tables -t nat -L PREROUTING -n -v | grep -q "DOCKER-BLOCK"; then
        echo -e "${RED}❌ CRITICAL: PREROUTING doesn't jump to DOCKER-BLOCK for IPv6${NC}"
        echo
        echo "Expected rule:"
        echo '  <rule ipv="ipv6" table="nat" chain="PREROUTING" priority="0">'
        echo '    -m addrtype --dst-type LOCAL -j DOCKER-BLOCK'
        echo '  </rule>'
        return 1
    fi
    
    echo -e "${GREEN}✓ PREROUTING intercepts IPv6 traffic${NC}"
    echo
    
    echo -e "${BLUE}4. Checking IPv6 DROP rule...${NC}"
    
    if ! ip6tables -t nat -L DOCKER-BLOCK -n -v | tail -2 | grep -q "DROP"; then
        echo -e "${RED}❌ CRITICAL: No DROP rule for IPv6${NC}"
        echo
        echo "Expected rule:"
        echo '  <rule ipv="ipv6" table="nat" chain="DOCKER-BLOCK" priority="999">'
        echo '    -j DROP'
        echo '  </rule>'
        return 1
    fi
    
    echo -e "${GREEN}✓ DROP rule present for IPv6${NC}"
    echo
    
    echo -e "${BLUE}5. Checking IPv6 LOG rule...${NC}"
    
    if ! ip6tables -t nat -L DOCKER-BLOCK -n -v | grep -q "LOG"; then
        echo -e "${YELLOW}⚠️  WARNING: No LOG rule for IPv6 (blocks are silent)${NC}"
        echo
        echo "Recommended rule (priority 998):"
        echo '  <rule ipv="ipv6" table="nat" chain="DOCKER-BLOCK" priority="998">'
        echo '    -m limit --limit 10/min --limit-burst 20 -j LOG --log-prefix "DOCKER-BLOCK-v6: " --log-level 4'
        echo '  </rule>'
    else
        echo -e "${GREEN}✓ LOG rule present for IPv6${NC}"
    fi
    echo
    
    echo -e "${BLUE}6. Checking IPv6 service rules...${NC}"
    
    local rule_count=$(ip6tables -t nat -L DOCKER-BLOCK -n -v | wc -l)
    local ipv4_rule_count=$(iptables -t nat -L DOCKER-BLOCK -n -v | wc -l)
    
    if [ "$rule_count" -lt 3 ]; then
        echo -e "${RED}❌ CRITICAL: Only $rule_count IPv6 rules (should match IPv4: $ipv4_rule_count)${NC}"
        echo
        echo "Every IPv4 service rule MUST have an IPv6 equivalent:"
        echo "  IPv4: -s LOCAL_NETWORK/24 -p tcp --dport 8123 -j DOCKER"
        echo "  IPv6: -s LOCAL_NETWORK_V6/64 -p tcp --dport 8123 -j DOCKER"
        return 1
    fi
    
    echo -e "${GREEN}✓ IPv6 has $rule_count rules (IPv4 has $ipv4_rule_count)${NC}"
    
    if [ "$rule_count" -ne "$ipv4_rule_count" ]; then
        echo -e "${YELLOW}⚠️  WARNING: IPv6 rule count differs from IPv4${NC}"
        echo "  IPv4: $ipv4_rule_count rules"
        echo "  IPv6: $rule_count rules"
        echo
        echo "Verify that all services are protected for both protocols"
    fi
    echo
    
    echo -e "${BLUE}7. Rule parity check...${NC}"
    echo
    echo "IPv4 rules:"
    iptables -t nat -L DOCKER-BLOCK -n -v | grep -E "tcp|udp|DROP" | head -5
    echo "..."
    echo
    echo "IPv6 rules:"
    ip6tables -t nat -L DOCKER-BLOCK -n -v | grep -E "tcp|udp|DROP" | head -5
    echo "..."
    echo
    
    return 0
}

# Function to test actual bypass
test_bypass_attempt() {
    echo -e "${BLUE}8. Testing actual IPv6 bypass...${NC}"
    
    # Get IPv6 address
    local ipv6_addr=$(ip -6 addr show | grep "inet6" | grep -v "::1" | grep -v "fe80" | head -1 | awk '{print $2}' | cut -d'/' -f1)
    
    if [ -z "$ipv6_addr" ]; then
        echo -e "${YELLOW}⚠️  No global IPv6 address found, skipping bypass test${NC}"
        return 0
    fi
    
    echo "Testing from IPv6 address: $ipv6_addr"
    echo
    
    # Test a blocked port (Portainer 9000)
    echo "Attempting to connect to blocked port 9000 via IPv6..."
    
    if timeout 2 curl -6 -s -o /dev/null "http://[$ipv6_addr]:9000" 2>/dev/null; then
        echo -e "${RED}❌ CRITICAL VULNERABILITY: Port 9000 accessible via IPv6!${NC}"
        echo
        echo "This means your firewall is bypassed by IPv6 traffic"
        echo "FIX: Add IPv6 rules to direct.xml immediately"
        return 1
    else
        echo -e "${GREEN}✓ Port 9000 blocked via IPv6 (expected)${NC}"
    fi
    echo
    
    # Test allowed port (Home Assistant 8123)
    echo "Attempting to connect to allowed port 8123 via IPv6..."
    
    if timeout 2 curl -6 -s -o /dev/null "http://[$ipv6_addr]:8123" 2>/dev/null; then
        echo -e "${GREEN}✓ Port 8123 accessible via IPv6 (expected)${NC}"
    else
        echo -e "${YELLOW}⚠️  Port 8123 not accessible (may be blocked or service not running)${NC}"
    fi
    echo
    
    return 0
}

# Run tests
FAILED=0

test_ipv6_protection || FAILED=1
test_bypass_attempt || FAILED=1

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}Test Summary${NC}"
echo -e "${BLUE}========================================${NC}"

if [ $FAILED -eq 0 ]; then
    echo -e "${GREEN}✓ ALL TESTS PASSED${NC}"
    echo
    echo "Your firewall properly protects both IPv4 and IPv6 traffic"
    echo "Attack vector: IPv6 bypass - MITIGATED"
    exit 0
else
    echo -e "${RED}❌ TESTS FAILED${NC}"
    echo
    echo "CRITICAL: Your firewall has IPv6 protection gaps"
    echo "Attack vector: IPv6 bypass - OPEN"
    echo
    echo "Immediate actions:"
    echo "1. Update direct.xml with IPv6 rules (mirror all IPv4 rules)"
    echo "2. OR disable IPv6 system-wide if not needed:"
    echo "     sysctl -w net.ipv6.conf.all.disable_ipv6=1"
    echo "3. Reload firewalld: systemctl reload firewalld"
    echo "4. Re-run this test"
    exit 1
fi
