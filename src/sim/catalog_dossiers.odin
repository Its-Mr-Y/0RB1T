package sim

import "core:fmt"
import "core:strings"

// =========================================================================
// PRECISION ORBITAL SYSTEMS — CURATED FIELD DOSSIERS (Zero duplicates)
// Single source of truth for both native CLI/tests and 0rb1t-core.wasm.
// =========================================================================

Derelict_Dossier :: struct {
	code, former_name, operator: string,
	year_lost:                   int,
	failure_mode, transponder:   string,
	repurpose_note:              string,
}

Unid_Dossier :: struct {
	initial_sig, spectral_hint, classified_note: string,
}

Small_Body_Dossier :: struct {
	nickname, kind, survey_note, hazard_note: string,
}

Contract_Template :: struct {
	category, client, title, brief: string,
	reward_usd:                     i64,
}

Rival_Agency_Profile :: struct {
	callsign, full_name, specialty, relay_policy: string,
}

Satellite_Dossier :: struct {
	code, mission, service_note, bus_tag: string,
}

Infra_Dossier :: struct {
	body, site_name, resource_note: string,
}

Spectral_Signature_Profile :: struct {
	band, signature_code, diagnostic: string,
	value_mult:                       f64,
}

DERELICT_DOSSIERS := []Derelict_Dossier{
	{"DER-POS-001", "Meridian 7", "Precision Orbital Systems", 2031,
		"A seized propellant isolation valve left the attitude thrusters pressurized after the GEO disposal burn.",
		"POS-M7 2245.5 MHZ",
		"Recover the Ku-band reflectors once the spacecraft finishes expressing its residual torque."},
	{"DER-POS-002", "Selene Relay 2", "Cislunar Transit Consortium", 2031,
		"A stuck-open roll valve exhausted the hydrazine reserve during high lunar orbit insertion.",
		"SR2-HLO-SAFE-2263MHZ",
		"Despin the bus before recovering the high-gain dish, preferably in that order."},
	{"DER-POS-003", "Ares Beacon 4", "Aster Transit Consortium", 2032,
		"A fractured oxidizer feed line aborted Mars orbit insertion, leaving the relay in heliocentric drift.",
		"AB4 X-BAND 8415.6 MHZ",
		"High-gain assembly and star trackers remain flight-qualified for indefinite cruise."},
	{"DER-POS-004", "Libration Surveyor 2", "Helios Survey Group", 2034,
		"A leaking attitude thruster depleted stationkeeping fuel during an L4 halo trim.",
		"LS2 L4 ATT HOLD",
		"Retain as a passive optical navigation landmark; its tumble now functions as an unplanned all-sky scan."},
	{"DER-POS-005", "Vesta Ion 3", "Belt Resources Consortium", 2034,
		"A seized xenon regulator starved both Hall thrusters fourteen months into the main-belt spiral.",
		"VI3 X-BAND COAST",
		"Recover the intact xenon tank and retain the regulator as a certified flow restrictor."},
	{"DER-POS-006", "Equatorial Link 6B", "Arcspan Telecom", 2030,
		"A welded battery isolation relay prevented transmitter shutdown after end-of-life passivation.",
		"EL6B 4198.5 MHZ CW",
		"Continuous unmodulated carrier still usable for passive ionospheric calibration."},
	{"DER-POS-007", "Boreal Radar 9", "Polar Watch Agency", 2033,
		"An uncommanded reaction-wheel overspeed fractured the SAR boom latch during eclipse exit.",
		"BR9 S-BAND BEACON",
		"Bus avionics and X-band transponder respond cleanly when illuminated at >40 deg solar angle."},
	{"DER-POS-008", "Pelorus Nav 14", "Maritime GNSS Office", 2029,
		"Dual rubidium clock failure dropped navigation integrity below flight-safety threshold in MEO.",
		"PN14 L1-TEST",
		"Refurbish as an orbital time-transfer relay once a fresh OCXO payload is docked."},
	{"DER-POS-009", "Juno-Class Tug 1", "Kronos Orbital Logistics", 2035,
		"Cryogenic boil-off during a 19-day solar conjunction left the upper stage dry prior to Phobos capture.",
		"KT1-SAFE-8421MHZ",
		"Zero structural fatigue; ideal candidate for orbital propellant depot conversion."},
	{"DER-POS-010", "Heliostat 11", "Solar Power Pilot Corp", 2032,
		"A jammed deployment hinge left the port solar blanket folded at 22 degrees, causing chronic brownouts.",
		"HS11-LOWVOLT-CW",
		"One servicing arm pass releases the latch and restores 6.4 kW of array output."},
	{"DER-POS-011", "Caliban Mapper", "Outer Belt Directorate", 2036,
		"Single-event upset during a G4 proton storm locked the flight computer in bootloader recovery.",
		"CM-BOOT-2278.5MHZ",
		"Hardware healthy; close-range high-gain uplink can reflash flight software and reclaim the relay."},
	{"DER-POS-012", "Nadir Weather 5", "Global Climate Desk", 2028,
		"Micro-meteoroid perforation of the radiator loop forced permanent thermal safe-mode in SSO.",
		"NW5-THERM-SAFE",
		"Optical bench degraded, but the polar S-band repeater still bridges high-latitude passes cleanly."},
}

UNID_DOSSIERS := []Unid_Dossier{
	{"Intermittent optical glints coincide with a fluctuating radar cross-section.",
		"High visible reflectance with a shallow 0.83 um aluminum oxide absorption dip.",
		"Orbital fit and reflectance spectra confirm a detached aluminized fairing panel in passive tumble."},
	{"Faint optical counterpart tracks a compact radar echo at low phase angle.",
		"Flat carbonaceous slope (albedo 0.04) with a weak 0.7 um hydrated phyllosilicate band.",
		"Multi-epoch fit confirms a dark C-type near-Earth asteroid rich in bound water."},
	{"Compact radar return holds rock-steady attitude with zero detectable RF beacon.",
		"Goldized polyimide thermal blanket and GaAs photovoltaic absorption edge.",
		"Orbital phasing and coating spectra match an uncatalogued reconnaissance relay under emission control."},
	{"Optical stack resolves a compact nucleus with a subtle antisolar dust fan.",
		"Weak OH emission at 308 nm superimposed on a reddened icy continuum.",
		"Trajectory and gas spectra confirm an outgassing main-belt comet fragment."},
	{"Weak radar track crosses local traffic on a high-inclination retrograde plane.",
		"Crystalline silicon cell edge paired with intermittent titanium structural glints.",
		"Ballistic solution identifies an unannounced experimental cubesat carrier."},
	{"Elongated cylindrical return flashes every 14.2 seconds with double-peaked lightcurve.",
		"Bare 2195 Al-Li tank wall and residual multilayer insulation strips.",
		"Spin harmonic and spectra confirm a spent cryogenic upper stage venting residual pressurant."},
	{"High-albedo point source shows metallic radar polarization ratio (>0.45).",
		"Featureless red-sloped continuum matching iron-nickel-cobalt alloy grains.",
		"Assay locks an exposed M-type metallic core fragment with elevated platinum-group enrichment."},
	{"Hyperbolic excess velocity detected well outside the ecliptic plane.",
		"Anomalous volatile CO/H2O ratio inconsistent with Oort Cloud parent populations.",
		"Orbital solution confirms an interstellar interloper on a single non-returning solar flyby."},
	{"Paired co-orbital returns separated by 180 meters maintain synchronized period.",
		"Matched thermal emissivity and identical S-band passive radar resonances.",
		"Resolved as a tethered formation-flying demonstrator whose beacon expired mid-test."},
	{"Low-eccentricity track lurks near an Earth-Moon libration resonance.",
		"Weathered lunar basaltic plagioclase signature with zero artificial alloy lines.",
		"Classified as a temporary minimoon captured from lunar impact ejecta."},
}

SMALL_BODY_DOSSIERS := []Small_Body_Dossier{
	{"24 Themis", "asteroid",
		"Infrared spectra confirm widespread surface water-ice frost and complex organics on a large C-type parent body.",
		"Orbits just inside Jupiter's 2:1 mean-motion resonance; debris here slowly excites in eccentricity."},
	{"433 Eros", "asteroid",
		"S-type silicate regolith dominated by olivine, pyroxene, and dispersed nickel-iron grains.",
		"Mars-crossing Amor orbit grants frequent low-delta-v Earth launch windows without crossing Earth's path."},
	{"16 Psyche", "asteroid",
		"High radar albedo and bulk density point to an exposed iron-nickel protoplanetary core rich in platinum-group metals.",
		"Main-belt inclination demands plane-change budgeting or a careful Lambert departure window."},
	{"101955 Bennu", "asteroid",
		"Loose rubble-pile carbonaceous asteroid packed with hydrated clays and accessible surface volatiles.",
		"Yarkovsky thermal drift steadily nudges perihelion; close Earth approaches require long-term tracking."},
	{"162173 Ryugu", "asteroid",
		"Spinning-top C-type rubble pile with exceptionally low escape velocity and abundant carbon-bearing minerals.",
		"Low surface gravity means mining anchors must manage recoil carefully to avoid lifting off."},
	{"25143 Itokawa", "asteroid",
		"Bilobed S-type contact binary held together largely by microgravity and weak regolith cohesion.",
		"Rapid spin-state evolution makes kinetic deflection sensitive to impact geometry."},
	{"3200 Phaethon", "asteroid",
		"Rock-comet parent of the Geminid meteor stream; thermal fracturing exposes fresh interior silicates at perihelion.",
		"Deep 0.14 AU perihelion imposes brutal thermal load on visiting spacecraft."},
	{"4179 Toutatis", "asteroid",
		"Non-principal-axis tumbler exhibiting chaotic rotation across two distinct periods.",
		"Complex tumbling requires dedicated attitude-matching or detumble burns prior to docking."},
	{"1P/Halley", "comet",
		"Classic periodic retrograde nucleus with active water, CO, and methane jets near inner-system passage.",
		"Retrograde heliocentric velocity produces extreme closing speeds (>65 km/s) for direct intercepts."},
	{"67P/Churyumov", "comet",
		"Bilobed Jupiter-family comet rich in water ice, molecular oxygen, and refractory organic dust.",
		"Outgassing coma drag perturbs low-altitude stationkeeping orbits near perihelion."},
	{"C/2026 Varga-Lin", "comet",
		"Hyperactive CO outgassing beyond 8 AU indicates pristine subsurface volatile reservoirs.",
		"Upcoming Jovian sphere-of-influence passage could dramatically shorten its millennial return period."},
	{"2I/Interloper", "comet",
		"Carbon-monoxide-rich interstellar nucleus traversing the inner Solar System on an unbound hyperbola.",
		"Narrow intercept window before solar escape; high departure delta-v required."},
}

CONTRACT_TEMPLATES := []Contract_Template{
	{"debris_clearance", "Orbital Traffic Authority", "POLAR UPPER STAGE DISPOSAL",
		"Intercept spent stage in crowded 780 km sun-synchronous shell and clear the collision hazard.", 2_450_000},
	{"asteroid_survey", "Helios Metals Consortium", "METALLIC CORE SPECTRAL ASSAY",
		"Deliver calibrated Level-4 mass-spectrometry valuation for a platinum-bearing M-type target.", 1_850_000},
	{"satellite_servicing", "Aether SatCom Corp", "STATIONKEEPING THRUSTER OVERHAUL",
		"Rendezvous with degraded commercial relay, restore bus health to 100%, and clear attitude faults.", 920_000},
	{"unid_classification", "Deep Space Surveillance Desk", "ANOMALOUS TRACK IDENTIFICATION",
		"Establish multi-epoch orbital solution and spectral identity for an unclassified deep-space contact.", 780_000},
	{"comet_sample", "Planetary Science Directorate", "VOLATILE COMA SAMPLE RETURN",
		"Fly through active cometary coma and return pristine volatile-ice telemetry before perihelion exit.", 1_950_000},
	{"moon_mapping", "Jovian Exploration Office", "ORBITAL RADAR SURFACE MAPPING",
		"Expand high-resolution radar altimetry and deploy surface beacon coverage on target moon.", 2_100_000},
	{"planetary_defense", "IAD Planetary Defense Office", "KINETIC DEFLECTION VERIFICATION",
		"Execute momentum-transfer strike on flagged Earth-crossing asteroid and verify orbital shift.", 3_600_000},
	{"isru_delivery", "Cislunar Propellant Guild", "ORBITAL DEPOT ICE ELECTROLYSIS",
		"Establish automated volatile-ice haul from C-type asteroid to station propellant depot.", 2_250_000},
}

RIVAL_AGENCIES := []Rival_Agency_Profile{
	{"MERIDIAN", "Meridian Orbital Resources", "Near-Earth asteroid prospecting & ISRU depots", "Public relays open at standard toll"},
	{"KRONOS-OPS", "Kronos Heavy Logistics", "Outer-planet nuclear thermal tugs & Jovian stations", "Commercial relay discounts in Mars/Jupiter zones"},
	{"COM-AETHER", "Aether SatCom Consortium", "High-throughput GEO & Lagrange optical backbones", "Discounted relay access for verified science partners"},
	{"LUNA-AUTH", "Cislunar Transit Authority", "Earth-Moon L2 relays & Shackleton ice logistics", "Open EM-L2 bridge supporting lunar farside ops"},
	{"ARES-NET", "Ares Deep-Space Network", "Mars aerocapture cargo fleets & Phobos depots", "Shared Mars-zone telemetry routing"},
	{"HELIOS-GROUP", "Helios Spectral Directorate", "Automated deep-sky astrometry & comet intercepts", "Cooperative triangulation & ephemeris exchange"},
}

SATELLITE_DOSSIERS := []Satellite_Dossier{
	{"SAT-0001", "EchoSweep SAR-4", "Phased-array synthetic aperture radar showing 12% transmit-module thermal drift.", "LEO-SAR-2200"},
	{"SAT-0002", "Chronos GNSS-19", "Navigation clock drift approaching tolerance; propulsion trim and bus reset requested.", "MEO-NAV-1400"},
	{"SAT-0003", "Meridian-Comms 8", "Momentum wheels saturated after solar storm torque; hydrazine desaturation overdue.", "GEO-COM-4100"},
	{"SAT-0004", "Boreal-Optics 3", "Sun-synchronous earth imager with degraded star-tracker baffle after micrometeoroid grazing.", "SSO-OPT-980"},
	{"SAT-0005", "Atmos-Lidar 6", "Laser altimeter cooling loop operating on backup pump; bus servicing extends life 4 years.", "LEO-SCI-1650"},
	{"SAT-0006", "Aether-Ka 12", "Spot-beam transponder nominal, but east-west stationkeeping margin below 30 days.", "GEO-KA-3800"},
	{"SAT-0007", "Helios-Mag 2", "Magnetosphere monitor reporting elevated solar-cell degradation in Van Allen slot.", "HEO-MAG-720"},
	{"SAT-0008", "Pelorus-AIS 11", "Maritime vessel tracking constellation node awaiting firmware patch and gyro calibration.", "LEO-AIS-460"},
}

INFRA_DOSSIERS := []Infra_Dossier{
	{"Luna", "Shackleton Polar Outpost", "Permanently shadowed polar craters supply water ice for electrolytic LH2/LOX propellant."},
	{"Phobos", "Stickney Tether Depot", "Low escape velocity and carbonaceous regolith make Phobos a natural Mars-system fuel dock."},
	{"Deimos", "Swift Outer Relay Hub", "High Martian orbit provides near-continuous line-of-sight to both Mars surface and Earth."},
	{"Io", "Loki Patera Watchpost", "Extreme Jovian radiation belt demands hardened avionics; tracks sulfur-dioxide volcanic plumes."},
	{"Europa", "Conamara Ice Station", "Subsurface ocean plumes and clean water-ice crust support deep-Jovian ISRU refueling."},
	{"Ganymede", "Galileo Regio Base", "Intrinsic magnetosphere shelters orbital shipyards from Jupiter's fiercest trapped radiation."},
	{"Callisto", "Valhalla Basin Depot", "Sits outside Jupiter's lethal inner radiation belt; premier staging hub for outer-planet fleets."},
	{"Titan", "Kraken Mare Refinery", "Dense nitrogen atmosphere enables low-cost aerocapture; hydrocarbon seas offer abundant methane fuel."},
	{"Enceladus", "Baghdad Sulcus Collector", "Cryovolcanic south-polar plumes eject pure water vapor straight into orbit for zero-landing harvesting."},
}

SPECTRAL_PROFILES := []Spectral_Signature_Profile{
	{"X-Band 8.4 GHz", "XB84-PHASELOCK", "Coherent carrier with symmetric telemetry sidebands indicates active deep-space transponder.", 1.65},
	{"Ka-Band 32 GHz", "KA32-OSCDRIFT", "Progressive carrier drift reveals uncompensated thermal cycling in local oscillator.", 1.55},
	{"S-Band 2.2 GHz", "SB22-DOPPLER", "Smooth sinusoidal Doppler curve constrains orbital period and radial velocity cleanly.", 1.45},
	{"SWIR 1.94 um", "SWIR-H2O-1940", "Deep paired absorption at 1.4 and 1.94 um confirms hydrated phyllosilicates and bound water.", 1.85},
	{"SWIR 1.50 um", "SWIR-ICE-1500", "Sharp 1.50 um trough confirms exposed crystalline water ice suitable for ISRU cracking.", 1.90},
	{"Radar Pol 0.48", "FENI-CORE-M", "Elevated circular polarization ratio and flat red continuum confirm dense Fe-Ni-Pt metallic alloy.", 2.15},
	{"UV 308 nm", "OH-COMA-308", "Strong hydroxyl emission over dusty continuum confirms active cometary sublimation.", 1.95},
	{"Vis 0.83 um", "AL-OXIDE-830", "Broadband specular glint with 0.83 um aluminum absorption confirms artificial spacecraft hull.", 1.40},
}

// Serializes the curated dossiers once as JSON for the WASM UI (eliminating web/terminal/dossiers.js duplication).
dossiers_to_json :: proc(allocator := context.allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, `{"derelicts":[`)
	for d, i in DERELICT_DOSSIERS {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b, `{{"code":"%s","former_name":"%s","operator":"%s","year_lost":%d,"failure_mode":"%s","transponder":"%s","repurpose_note":"%s"}}`,
			json_escape(d.code), json_escape(d.former_name), json_escape(d.operator), d.year_lost,
			json_escape(d.failure_mode), json_escape(d.transponder), json_escape(d.repurpose_note))
	}
	strings.write_string(&b, `],"unids":[`)
	for d, i in UNID_DOSSIERS {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b, `{{"initial_sig":"%s","spectral_hint":"%s","classified_note":"%s"}}`,
			json_escape(d.initial_sig), json_escape(d.spectral_hint), json_escape(d.classified_note))
	}
	strings.write_string(&b, `],"small_bodies":[`)
	for d, i in SMALL_BODY_DOSSIERS {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b, `{{"nickname":"%s","kind":"%s","survey_note":"%s","hazard_note":"%s"}}`,
			json_escape(d.nickname), json_escape(d.kind), json_escape(d.survey_note), json_escape(d.hazard_note))
	}
	strings.write_string(&b, `],"satellites":[`)
	for d, i in SATELLITE_DOSSIERS {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b, `{{"code":"%s","mission":"%s","service_note":"%s","bus_tag":"%s"}}`,
			json_escape(d.code), json_escape(d.mission), json_escape(d.service_note), json_escape(d.bus_tag))
	}
	strings.write_string(&b, `],"infrastructure":[`)
	for d, i in INFRA_DOSSIERS {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b, `{{"body":"%s","site_name":"%s","resource_note":"%s"}}`,
			json_escape(d.body), json_escape(d.site_name), json_escape(d.resource_note))
	}
	strings.write_string(&b, `],"spectra":[`)
	for d, i in SPECTRAL_PROFILES {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b, `{{"band":"%s","signature_code":"%s","diagnostic":"%s","value_mult":%.2f}}`,
			json_escape(d.band), json_escape(d.signature_code), json_escape(d.diagnostic), d.value_mult)
	}
	strings.write_string(&b, `],"rivals":[`)
	for d, i in RIVAL_AGENCIES {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b, `{{"callsign":"%s","full_name":"%s","specialty":"%s","relay_policy":"%s"}}`,
			json_escape(d.callsign), json_escape(d.full_name), json_escape(d.specialty), json_escape(d.relay_policy))
	}
	strings.write_string(&b, `]}`)
	return strings.to_string(b)
}
