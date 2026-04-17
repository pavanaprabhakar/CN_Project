#!/usr/bin/env bash
# =============================================================================
#  run_experiment.sh – One-shot experiment launcher
# =============================================================================
#  Starts the POX controller in the background, waits for it to bind, then
#  runs the full delay-measurement suite and prints a summary.
#
#  Usage
#  -----
#    chmod +x run_experiment.sh
#    sudo ./run_experiment.sh [normal|block]
#
#    normal  → Scenario 1: all-pairs delay comparison (default)
#    block   → Scenario 2: h1↔h3 blocked, verify access control
#
#  Requirements
#  ------------
#    • POX installed at ~/pox (adjust POX_DIR below if different)
#    • This repo cloned anywhere; run from its directory
#    • Ubuntu with Mininet + OVS installed
#    • Run as root (sudo) because Mininet needs it
# =============================================================================

set -euo pipefail

# ── Config ────────────────────────────────────────────────────────────────────
POX_DIR="${HOME}/pox"           # adjust if your POX lives elsewhere
CONTROLLER_EXT="delay_monitor"  # POX component name (in pox/ext/)
POX_LOG="pox_controller.log"
SCENARIO="${1:-normal}"         # default to normal mode

# ── Colour helpers ────────────────────────────────────────────────────────────
GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

# ── Pre-flight checks ─────────────────────────────────────────────────────────
[ "$(id -u)" -eq 0 ] || error "Please run as root: sudo ./run_experiment.sh"
[ -d "$POX_DIR" ]    || error "POX directory not found: $POX_DIR"
command -v mn  >/dev/null 2>&1 || error "Mininet (mn) not found in PATH"
command -v ovs-vsctl >/dev/null 2>&1 || error "Open vSwitch not found"

# Copy controller to pox/ext so POX can find it
info "Installing delay_monitor into $POX_DIR/ext/"
cp delay_monitor.py "$POX_DIR/ext/${CONTROLLER_EXT}.py"

# ── Clean up any leftover Mininet state ───────────────────────────────────────
info "Cleaning up stale Mininet state …"
mn -c 2>/dev/null || true
pkill -f "pox.py" 2>/dev/null || true
sleep 1

# ── Start POX controller ──────────────────────────────────────────────────────
BLOCK_ARG=""
if [ "$SCENARIO" = "block" ]; then
    BLOCK_ARG="--block=True"
    info "Starting POX in BLOCKING mode (h1↔h3 will be dropped)"
else
    info "Starting POX in NORMAL mode"
fi

pushd "$POX_DIR" > /dev/null
python3 pox.py log.level --DEBUG $CONTROLLER_EXT $BLOCK_ARG \
    > "../$(dirname "$0")/$POX_LOG" 2>&1 &
POX_PID=$!
popd > /dev/null

info "POX started (PID $POX_PID) – log: $POX_LOG"

# Wait for POX to bind on port 6633
info "Waiting for controller to be ready on port 6633 …"
MAX_WAIT=15
COUNT=0
until ss -lnt | grep -q ':6633' || [ $COUNT -ge $MAX_WAIT ]; do
    sleep 1
    COUNT=$((COUNT + 1))
    echo -n "."
done
echo ""

if ! ss -lnt | grep -q ':6633'; then
    error "Controller did not bind on port 6633 after ${MAX_WAIT}s. Check $POX_LOG"
fi
info "Controller is ready ✓"
sleep 1

# ── Run the measurement suite ─────────────────────────────────────────────────
info "Running delay measurements (Scenario: $SCENARIO) …"
echo ""

if [ "$SCENARIO" = "block" ]; then
    python3 measure_delay.py --block
else
    python3 measure_delay.py
fi

# ── Tear down ─────────────────────────────────────────────────────────────────
info "Killing POX controller (PID $POX_PID) …"
kill "$POX_PID" 2>/dev/null || true

info "Cleaning up Mininet …"
mn -c 2>/dev/null || true

echo ""
info "Experiment complete. Check results_*.txt for the saved report."
info "POX log is in $POX_LOG"
