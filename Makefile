# =============================================================
#  Makefile — Passive TDR (ICE40UP5K)
#  Tools required: yosys, nextpnr-ice40, icepack, iceprog
# =============================================================

PROJ    = ptdr
TOP     = top
DEVICE  = up5k
PACKAGE = sg48
PCF     = $(PROJ).pcf

all: $(PROJ).bin

# 1. Synthesis
$(PROJ).json: $(TOP).v
	yosys -p "synth_ice40 -top $(TOP) -json $@" $<

# 2. Place and Route — 24 MHz (PLL output: 12 MHz OSC × 32 / 16)
$(PROJ).asc: $(PROJ).json $(PCF)
	nextpnr-ice40 --$(DEVICE) --package $(PACKAGE) \
	              --json $< --pcf $(PCF) --asc $@ \
	              --freq 24

# 3. Pack bitstream
$(PROJ).bin: $(PROJ).asc
	icepack $< $@

# 4. Flash to board  (run: make flash)
flash: $(PROJ).bin
	iceprog $<

# 5. Open serial monitor via screen (Linux/Mac)
#    For CoolTerm — open manually, see README
monitor:
	screen /dev/ttyUSB0 9600

clean:
	rm -f $(PROJ).json $(PROJ).asc $(PROJ).bin

.PHONY: all flash monitor clean
