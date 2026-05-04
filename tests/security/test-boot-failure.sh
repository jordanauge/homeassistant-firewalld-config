#!/bin/bash
# Test Bootstrap Failure Protection
# This test verifies that iptables-persistent provides protection even if firewalld fails to start

set -e

BLUE='\033[0;34m'
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}Bootstrap Failure Protection Test${NC}"
echo -e "${BLUE}========================================${NC}"
echo

# Check if running as root
if [ "$EUID" -ne 0 ]; then
    echo -e "${RED}Error: This test must be run as root${NC}"
    echo "Usage: sudo $0"
    exit 1
fi

# Backup current state
FIREWALLD_RUNNING=false
if systemctl is-active --quiet firewalld; then
    FIREWALLD_RUNNING=true
fi

# Function to restore state
restore_state() {
    echo
    echo -e "${BLUE}Restoring original state...${NC}"
    
    if [ "$FIREWALLD_RUNNING" = true ]; then
        systemctl start firewalld 2>/dev/null || true
        echo "✓ firewalld restarted"
    fi
    
    systemctl unmask firewalld 2>/dev/null || true
}

trap restore_state EXIT

# Test 1: Check if bootstrap rules are installed
test_bootstrap_installed() {
    echo -e "${BLUE}1. Checking for bootstrap rules...${NC}"
    
    if [ -f "/etc/iptables/rules.v4" ] || [ -f "/etc/sysconfig/iptables" ]; then
        echo -e "${GREEN}✓ Bootstrap rule files found${NC}"
        
        if systemctl is-enabled --quiet netfilter-persistent 2>/dev/null || \
           systemctl is-enabled --quiet iptables 2>/dev/null; then
            echo -e "${GREEN}✓ Bootstrap service enabled${NC}"
            return 0
        else
            echo -e "${YELLOW}⚠️  Bootstrap files exist but service not enabled${NC}"
            return 1
        fi
    else
        echo -e "${YELLOW}⚠️  No bootstrap rules installed${NC}"
        echo
        echo "Bootstrap rules protect you if firewalld fails to start"
        echo "See: examples/iptables-persistent/README.md"
        echo
        return 1
    fi
}

# Test 2: Stop firewalld and verify protection
test_with_firewalld_stopped() {
    echo
    echo -e "${BLUE}2. Testing with firewalld stopped...${NC}"
    
    # Get current rules count
    local before_count=$(iptables -t nat -L DOCKER-BLOCK -n 2>/dev/null | wc -l || echo 0)
    
    echo "Rules before stop: $before_count"
    
    # Stop firewalld
    echo "Stopping firewalld..."
    systemctl stop firewalld
    sleep 2
    
    # Check if DOCKER-BLOCK chain still exists
    if ! iptables -t nat -L DOCKER-BLOCK -n &>/dev/null; then
        echo -e "${YELLOW}⚠️  DOCKER-BLOCK chain disappeared (expected without bootstrap)${NC}"
        echo
        echo "Without bootstrap rules, you have NO protection if firewalld fails"
        echo "Current state: VULNERABLE"
        return 1
    fi
    
    # Check if rules are still present
    local after_count=$(iptables -t nat -L DOCKER-BLOCK -n 2>/dev/null | wc -l || echo 0)
    echo "Rules after stop: $after_count"
    
    if [ "$after_count" -lt 3 ]; then
        echo -e "${YELLOW}⚠️  Only $after_count rules remain (no effective protection)${NC}"
        echo
        echo "Bootstrap rules are missing or incomplete"
        return 1
    fi
    
    # Check for DROP rule specifically
    if ! iptables -t nat -L DOCKER-BLOCK -n -v | grep -q "DROP"; then
        echo -e "${YELLOW}⚠️  No DROP rule in bootstrap (default-deny missing)${NC}"
        return 1
    fi
    
    echo -e "${GREEN}✓ Protection persists with firewalld stopped${NC}"
    echo "  Chain: DOCKER-BLOCK exists"
    echo "  Rules: $after_count rules active"
    echo "  Policy: Default-deny (DROP rule present)"
    
    return 0
}

# Test 3: Mask firewalld (simulate boot failure)
test_boot_failure_scenario() {
    echo
    echo -e "${BLUE}3. Testing boot failure scenario...${NC}"
    
    # Mask firewalld (prevents it from starting)
    echo "Masking firewalld (simulates service failure)..."
    systemctl mask firewalld
    sleep 1
    
    # Try to start it (should fail)
    if systemctl start firewalld 2>/dev/null; then
        echo -e "${RED}❌ firewalld started despite being masked (unexpected)${NC}"
        return 1
    fi
    
    echo "✓ firewalld prevented from starting (as expected)"
    echo
    
    # Check if bootstrap rules would protect us
    if ! iptables -t nat -L DOCKER-BLOCK -n &>/dev/null; then
        echo -e "${RED}❌ CRITICAL: No protection without firewalld${NC}"
        echo
        echo "Scenario: System boots, firewalld fails to start"
        echo "Current state: VULNERABLE"
        echo "Attack vector: Boot-time failure - OPEN"
        echo
        echo "FIX: Install iptables-persistent bootstrap rules"
        echo "See: examples/iptables-persistent/README.md"
        return 1
    fi
    
    # Verify DROP rule
    if ! iptables -t nat -L DOCKER-BLOCK -n -v | grep -q "DROP"; then
        echo -e "${RED}❌ CRITICAL: Bootstrap rules exist but no DROP rule${NC}"
        echo "This provides false sense of security - still vulnerable"
        return 1
    fi
    
    echo -e "${GREEN}✓ Bootstrap rules provide protection${NC}"
    echo "  Status: firewalld FAILED (masked)"
    echo "  Protection: YES (bootstrap layer active)"
    echo "  Attack vector: Boot-time failure - MITIGATED"
    
    return 0
}

# Test 4: Verify rule content
test_bootstrap_rule_quality() {
    echo
    echo -e "${BLUE}4. Checking bootstrap rule quality...${NC}"
    
    if ! iptables -t nat -L DOCKER-BLOCK -n &>/dev/null; then
        echo -e "${YELLOW}⚠️  No bootstrap rules to check${NC}"
        return 1
    fi
    
    local rules=$(iptables -t nat -L DOCKER-BLOCK -n -v)
    local issues=0
    
    # Check for Home Assistant rule
    if echo "$rules" | grep -q "dpt:8123"; then
        echo -e "${GREEN}✓ Home Assistant (8123) protected${NC}"
    else
        echo -e "${YELLOW}⚠️  Home Assistant (8123) not in bootstrap${NC}"
        issues=$((issues + 1))
    fi
    
    # Check for rate limiting
    if echo "$rules" | grep -q "connlimit"; then
        echo -e "${GREEN}✓ Rate limiting enabled${NC}"
    else
        echo -e "${YELLOW}⚠️  No rate limiting in bootstrap${NC}"
        issues=$((issues + 1))
    fi
    
    # Check for logging
    if echo "$rules" | grep -q "LOG"; then
        echo -e "${GREEN}✓ Logging enabled${NC}"
    else
        echo -e "${YELLOW}⚠️  No logging in bootstrap${NC}"
        echo "  (You won't see blocked attempts in logs)"
    fi
    
    # Check for DROP rule
    if echo "$rules" | grep -q "DROP"; then
        echo -e "${GREEN}✓ Default-deny policy (DROP)${NC}"
    else
        echo -e "${RED}❌ CRITICAL: No DROP rule (not default-deny)${NC}"
        issues=$((issues + 1))
    fi
    
    # Check IPv6
    if ip6tables -t nat -L DOCKER-BLOCK -n &>/dev/null; then
        if ip6tables -t nat -L DOCKER-BLOCK -n -v | grep -q "DROP"; then
            echo -e "${GREEN}✓ IPv6 bootstrap protection${NC}"
        else
            echo -e "${YELLOW}⚠️  IPv6 bootstrap incomplete${NC}"
            issues=$((issues + 1))
        fi
    else
        echo -e "${YELLOW}⚠️  No IPv6 bootstrap rules${NC}"
        issues=$((issues + 1))
    fi
    
    echo
    if [ $issues -eq 0 ]; then
        echo -e "${GREEN}Bootstrap rules are high quality${NC}"
        return 0
    else
        echo -e "${YELLOW}Bootstrap rules have $issues issues${NC}"
        echo "Consider updating bootstrap rules for better protection"
        return 1
    fi
}

# Test 5: Load order verification
test_load_order() {
    echo
    echo -e "${BLUE}5. Checking service load order...${NC}"
    
    # Unmask firewalld first
    systemctl unmask firewalld 2>/dev/null || true
    
    if systemctl is-enabled --quiet netfilter-persistent 2>/dev/null; then
        echo -e "${GREEN}✓ netfilter-persistent service enabled${NC}"
        
        # Check if it loads before firewalld
        if systemctl list-dependencies firewalld.service --reverse 2>/dev/null | grep -q "netfilter-persistent"; then
            echo -e "${GREEN}✓ netfilter-persistent loads before firewalld${NC}"
        else
            echo -e "${YELLOW}⚠️  Load order not verified (may still work)${NC}"
        fi
    elif systemctl is-enabled --quiet iptables 2>/dev/null; then
        echo -e "${GREEN}✓ iptables service enabled${NC}"
    else
        echo -e "${YELLOW}⚠️  No bootstrap service enabled${NC}"
        return 1
    fi
    
    return 0
}

# Run tests
FAILED=0

test_bootstrap_installed || FAILED=$((FAILED + 1))
test_with_firewalld_stopped || FAILED=$((FAILED + 1))
test_boot_failure_scenario || FAILED=$((FAILED + 1))
test_bootstrap_rule_quality || FAILED=$((FAILED + 1))
test_load_order || FAILED=$((FAILED + 1))

echo
echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}Test Summary${NC}"
echo -e "${BLUE}========================================${NC}"

if [ $FAILED -eq 0 ]; then
    echo -e "${GREEN}✓ ALL TESTS PASSED${NC}"
    echo
    echo "Your system has proper bootstrap protection:"
    echo "  • iptables-persistent installed and enabled"
    echo "  • Bootstrap rules provide default-deny"
    echo "  • Protection works even if firewalld fails"
    echo "  • Attack vector: Boot-time failure - MITIGATED"
    exit 0
elif [ $FAILED -eq 5 ]; then
    echo -e "${RED}❌ NO BOOTSTRAP PROTECTION${NC}"
    echo
    echo "CRITICAL: You have NO protection if firewalld fails to start"
    echo
    echo "Scenarios where you're vulnerable:"
    echo "  • System boots with firewalld service failure"
    echo "  • firewalld package missing/corrupted"
    echo "  • Systemd issues preventing firewalld start"
    echo "  • Configuration errors blocking firewalld"
    echo
    echo "Attack vector: Boot-time failure - OPEN"
    echo
    echo "FIX: Install iptables-persistent bootstrap"
    echo "  1. cd examples/iptables-persistent/"
    echo "  2. Follow README.md installation instructions"
    echo "  3. Re-run this test"
    exit 1
else
    echo -e "${YELLOW}⚠️  PARTIAL PROTECTION ($FAILED issues)${NC}"
    echo
    echo "You have bootstrap rules but they need improvement"
    echo
    echo "Actions:"
    echo "  1. Review test output above for specific issues"
    echo "  2. Update bootstrap rules: examples/iptables-persistent/"
    echo "  3. Ensure service is enabled at boot"
    echo "  4. Re-run this test"
    exit 1
fi
