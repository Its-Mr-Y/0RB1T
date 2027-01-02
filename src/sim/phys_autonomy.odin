package sim

import "core:math"

// =========================================================================
// PROGRAMMABLE ONBOARD AUTONOMY ENGINE & PRE-COMMIT OFFLINE RISK FORECASTER
// =========================================================================

Risk_Severity :: enum {
    Nominal,
    Advisory,
    Warning,
    Critical,
}

Offline_Risk_Item :: struct {
    severity:  Risk_Severity,
    category:  string, // Static literal
    summary:   string, // Static literal (zero leaks)
    object_id: u64,
}

Offline_Risk_Report :: struct {
    items:          [12]Offline_Risk_Item,
    count:          int,
    max_severity:   Risk_Severity,
    safe_to_commit: bool,
}

Autonomy_Action_Kind :: enum {
    None,
    Enter_Safe_Mode,
    Exit_Safe_Mode,
    Evade_Conjunction,
    Station_Reboost,
    Abort_Capture_Standby,
}

Autonomy_Decision :: struct {
    action:      Autonomy_Action_Kind,
    dv_spent_ms: f64,
    triggered:   bool,
    note:        string, // Static literal
}

effective_autonomy_cfg :: proc(raw: Autonomy_Config) -> Autonomy_Config {
    def := default_autonomy_config()
    return Autonomy_Config{
        min_battery_reserve_pct = raw.min_battery_reserve_pct > 0.0 ? raw.min_battery_reserve_pct : def.min_battery_reserve_pct,
        conjunction_pc_thresh   = raw.conjunction_pc_thresh > 0.0 ? raw.conjunction_pc_thresh : def.conjunction_pc_thresh,
        auto_reboost_alt_km     = raw.auto_reboost_alt_km > 0.0 ? raw.auto_reboost_alt_km : def.auto_reboost_alt_km,
        max_rad_dose_krad       = raw.max_rad_dose_krad > 0.0 ? raw.max_rad_dose_krad : def.max_rad_dose_krad,
        abort_on_capture_short  = raw.abort_on_capture_short,
        max_evasion_dv_ms       = raw.max_evasion_dv_ms > 0.0 ? raw.max_evasion_dv_ms : def.max_evasion_dv_ms,
    }
}

@(private="file")
spend_craft_dv :: proc(obj: ^Space_Object, dv_ms: f64) {
    if dv_ms <= 0.0 { return }
    obj.dv_budget_ms = max(0.0, obj.dv_budget_ms - dv_ms)
    if obj.propellant_kg > 0.0 && obj.dry_mass_kg > 0.0 {
        spec := propulsion_spec(obj.propulsion)
        isp := spec.isp_s > 0.0 ? spec.isp_s : 300.0
        ve := isp * G0_M_S2
        wet := obj.dry_mass_kg + obj.propellant_kg
        used_kg := min(obj.propellant_kg, wet * (1.0 - math.exp(-dv_ms / ve)))
        obj.propellant_kg = max(0.0, obj.propellant_kg - used_kg)
        if obj.mass_kg > obj.dry_mass_kg {
            obj.mass_kg = max(obj.dry_mass_kg, obj.mass_kg - used_kg)
        }
    }
}

@(private="file")
orbit_raise_dv_ms :: proc(parent: Body_ID, r_peri, r_apo, new_rp, new_ra: f64) -> f64 {
    mu := body_mu(parent)
    if mu <= 0.0 || r_peri <= 0.0 || r_apo <= 0.0 || new_rp <= 0.0 || new_ra <= 0.0 {
        return 0.0
    }
    a_old := 0.5 * (r_peri + r_apo)
    a_mid := 0.5 * (r_peri + new_ra)
    a_new := 0.5 * (new_rp + new_ra)

    dv1 := 0.0
    if new_ra > r_apo + 1e-6 {
        v_p_old := math.sqrt(max(0.0, mu * (2.0 / r_peri - 1.0 / a_old)))
        v_p_mid := math.sqrt(max(0.0, mu * (2.0 / r_peri - 1.0 / a_mid)))
        dv1 = math.abs(v_p_mid - v_p_old) * 1000.0
    }

    dv2 := 0.0
    if new_rp > r_peri + 1e-6 {
        v_a_mid := math.sqrt(max(0.0, mu * (2.0 / new_ra - 1.0 / a_mid)))
        v_a_new := math.sqrt(max(0.0, mu * (2.0 / new_ra - 1.0 / a_new)))
        dv2 = math.abs(v_a_new - v_a_mid) * 1000.0
    }
    return dv1 + dv2
}

@(private="file")
push_risk_item :: proc(report: ^Offline_Risk_Report, item: Offline_Risk_Item) {
    if item.severity > report.max_severity {
        report.max_severity = item.severity
    }
    if report.max_severity >= .Warning {
        report.safe_to_commit = false
    }

    if report.count < len(report.items) {
        report.items[report.count] = item
        report.count += 1
        return
    }

    // Replace the lowest-severity entry so higher-severity risks are never crowded out.
    worst_idx := -1
    lowest_sev := item.severity
    for i in 0..<len(report.items) {
        if report.items[i].severity < lowest_sev {
            lowest_sev = report.items[i].severity
            worst_idx = i
        }
    }
    if worst_idx >= 0 {
        report.items[worst_idx] = item
    }
}

// Evaluates onboard autonomy rules deterministically for a probe or station.
evaluate_probe_autonomy :: proc(
    obj: ^Space_Object,
    warnings: []Conjunction_Warning,
    weather: Space_Weather_State,
    now_s: i64,
) -> Autonomy_Decision {
    if obj == nil || !obj.alive {
        return Autonomy_Decision{action = .None, note = "Vehicle offline"}
    }

    cfg := effective_autonomy_cfg(obj.autonomy_cfg)

    // 1. Radiation threshold / fault safe-mode protection
    if !obj.in_safe_mode && (obj.rad_fault || obj.rad_dose_krad >= cfg.max_rad_dose_krad) {
        obj.in_safe_mode = true
        return Autonomy_Decision{
            action    = .Enter_Safe_Mode,
            triggered = true,
            note      = "Radiation threshold exceeded; entering safe mode",
        }
    }

    // 2. Low battery safe-mode trigger when armed
    if .Auto_Low_Power_Safe_Mode in obj.autonomy_rules && obj.battery_cap_wh > 0.0 {
        batt_pct := (obj.battery_wh / obj.battery_cap_wh) * 100.0
        if !obj.in_safe_mode && batt_pct < cfg.min_battery_reserve_pct {
            obj.in_safe_mode = true
            return Autonomy_Decision{
                action    = .Enter_Safe_Mode,
                triggered = true,
                note      = "Battery below reserve threshold; entering safe mode",
            }
        }
    }

    // 3. Recovery exit from safe mode when battery > 70% and no radiation fault
    if obj.in_safe_mode && obj.battery_cap_wh > 0.0 {
        batt_pct := (obj.battery_wh / obj.battery_cap_wh) * 100.0
        if batt_pct > 70.0 && !obj.rad_fault && obj.rad_dose_krad < cfg.max_rad_dose_krad {
            obj.in_safe_mode = false
            return Autonomy_Decision{
                action    = .Exit_Safe_Mode,
                triggered = true,
                note      = "Battery recovered above 70%; exiting safe mode",
            }
        }
    }

    // 4. Autonomous conjunction evasion burn
    if .Auto_Evade_Conjunction in obj.autonomy_rules && len(warnings) > 0 && obj.dv_budget_ms >= 0.5 {
        best_found := false
        best_sev_score := -1.0
        best_w: Conjunction_Warning

        for w in warnings {
            if w.obj_a != obj.id && w.obj_b != obj.id { continue }
            if w.tca_s > 0 && w.tca_s < now_s - 300 { continue }

            pc_hit := w.pc > 0.0 && w.pc >= cfg.conjunction_pc_thresh
            miss_hit := w.pc <= 0.0 && w.miss_km >= 0.0 && w.miss_km < 5.0 && (w.obj_a != 0 || w.obj_b != 0)
            if !pc_hit && !miss_hit { continue }

            score := w.pc > 0.0 ? w.pc : (1.0 / max(0.05, w.miss_km))
            if !best_found || score > best_sev_score {
                best_found = true
                best_sev_score = score
                best_w = w
            }
        }

        if best_found {
            high_urg := (best_w.pc >= cfg.conjunction_pc_thresh * 10.0) || (best_w.pc <= 0.0 && best_w.miss_km < 1.5)
            desired_dv := high_urg ? cfg.max_evasion_dv_ms : min(cfg.max_evasion_dv_ms, 12.0)
            burn := min(desired_dv, obj.dv_budget_ms)
            if burn >= 0.5 {
                spend_craft_dv(obj, burn)
                pos, vel := kepler_to_state(obj.orbit, now_s)
                if v3_len(pos) > 1e-6 && body_mu(obj.orbit.parent) > 0.0 {
                    dir := v3_norm(vel)
                    new_vel := v3_add(vel, v3_scale(dir, burn / 1000.0))
                    obj.orbit = state_to_kepler(obj.orbit.parent, pos, new_vel, now_s)
                }
                return Autonomy_Decision{
                    action      = .Evade_Conjunction,
                    dv_spent_ms = burn,
                    triggered   = true,
                    note        = "Executed autonomous conjunction evasion burn",
                }
            }
        }
    }

    // 5. Space station & owned probe autonomous orbital station-keeping reboost below periapsis threshold
    if (obj.kind == .Space_Station || obj.kind == .Player_Probe) && obj.orbit.e < 1.0 && obj.orbit.a_km > 0.0 {
        body := SOLAR_BODIES[obj.orbit.parent]
        if body.atmo_top_km > 0.0 {
            r_peri := kepler_periapsis_km(obj.orbit)
            peri_alt_km := r_peri - body.radius_km
            if peri_alt_km < cfg.auto_reboost_alt_km {
                boost_margin := weather.storm_active ? 35.0 : 25.0
                target_alt_km := cfg.auto_reboost_alt_km + boost_margin
                r_target := body.radius_km + target_alt_km
                r_apo := kepler_apoapsis_km(obj.orbit)
                new_ra_goal := max(r_apo, r_target)

                dv_need := orbit_raise_dv_ms(obj.orbit.parent, r_peri, r_apo, r_target, new_ra_goal)
                craft_mass := max(100.0, obj.mass_kg)
                isp_rcs := 300.0
                depot_dv := (obj.kind == .Space_Station && obj.modules.propellant_depot_kg > 0.0) ? tsiolkovsky_dv_ms(isp_rcs, craft_mass + obj.modules.propellant_depot_kg, craft_mass) : 0.0
                avail_dv := max(0.0, obj.dv_budget_ms) + depot_dv

                if avail_dv >= 1.0 && dv_need > 0.0 {
                    burn := min(dv_need, avail_dv)
                    from_budget := min(burn, max(0.0, obj.dv_budget_ms))
                    if from_budget > 0.0 {
                        spend_craft_dv(obj, from_budget)
                    }
                    rem_burn := burn - from_budget
                    if rem_burn > 0.0 && obj.kind == .Space_Station && obj.modules.propellant_depot_kg > 0.0 {
                        ve := isp_rcs * G0_M_S2
                        used_depot := craft_mass * (math.exp(rem_burn / ve) - 1.0)
                        obj.modules.propellant_depot_kg = max(0.0, obj.modules.propellant_depot_kg - used_depot)
                    }

                    frac := clamp(burn / dv_need, 0.0, 1.0)
                    new_rp := r_peri + (r_target - r_peri) * frac
                    new_ra := max(r_apo, new_rp)
                    m_now := kepler_mean_anomaly_at(obj.orbit, now_s)
                    obj.orbit.a_km = 0.5 * (new_rp + new_ra)
                    obj.orbit.e = (new_ra - new_rp) / max(1e-6, new_ra + new_rp)
                    obj.orbit.m0_rad = m_now
                    obj.orbit.epoch_s = now_s

                    return Autonomy_Decision{
                        action      = .Station_Reboost,
                        dv_spent_ms = burn,
                        triggered   = true,
                        note        = obj.kind == .Space_Station ? "Executed autonomous station orbital reboost" : "Executed autonomous probe station-keeping reboost",
                    }
                }
            }
        }
    }

    return Autonomy_Decision{action = .None, note = "Nominal autonomy pass"}
}

// Pre-commit offline fairness scanner: surfaces foreseeable risks across all owned craft,
// stations, and active transfers before committing to offline time-skip.
forecast_offline_risks :: proc(
    u: ^Universe,
    es: ^Emergent_Sim_State,
    agency_id: string,
    lookahead_hours := 24.0,
) -> Offline_Risk_Report {
    report := Offline_Risk_Report{
        max_severity   = .Nominal,
        safe_to_commit = true,
    }
    if u == nil {
        return report
    }

    weather := es != nil ? es.weather : default_space_weather(u.now_s)
    lookahead_s := i64(max(1.0, lookahead_hours) * 3600.0)
    horizon_s := u.now_s + lookahead_s

    // 1. Active transfers: capture delta-v shortfall or disabled auto-capture rule
    if es != nil {
        for tr in es.transfers {
            if tr.completed || tr.agency_id != agency_id { continue }
            probe, ok_p := universe_find_object(u, tr.probe_id)
            if !ok_p || !probe.alive { continue }

            if tr.dv_capture_ms > 0.0 && probe.dv_budget_ms < tr.dv_capture_ms {
                sev := tr.arrive_s <= horizon_s ? Risk_Severity.Critical : Risk_Severity.Warning
                push_risk_item(&report, Offline_Risk_Item{
                    severity  = sev,
                    category  = "CAPTURE_DV_SHORTFALL",
                    summary   = "Active transfer probe lacks delta-v for destination capture burn",
                    object_id = probe.id,
                })
            } else if tr.dv_capture_ms > 0.0 && .Auto_Capture_Burn not_in tr.rules {
                sev := tr.arrive_s <= horizon_s ? Risk_Severity.Critical : Risk_Severity.Warning
                push_risk_item(&report, Offline_Risk_Item{
                    severity  = sev,
                    category  = "CAPTURE_RULE_DISABLED",
                    summary   = "Auto capture burn disabled on active transfer; probe will fly by",
                    object_id = probe.id,
                })
            }
        }

        // 2. High-Pc conjunction warnings against owned craft/stations
        for w in es.warnings {
            if w.tca_s > 0 && (w.tca_s < u.now_s - 60 || w.tca_s > horizon_s) { continue }
            pids := [2]u64{w.obj_a, w.obj_b}
            for pid in pids {
                if pid == 0 { continue }
                obj, ok_o := universe_find_object(u, pid)
                if !ok_o || !obj.alive || obj.owner_agency != agency_id { continue }

                cfg := effective_autonomy_cfg(obj.autonomy_cfg)
                pc_hit := w.pc > 0.0 && w.pc >= cfg.conjunction_pc_thresh
                miss_hit := w.pc <= 0.0 && w.miss_km >= 0.0 && w.miss_km < 5.0
                if !pc_hit && !miss_hit { continue }

                cant_evade := (.Auto_Evade_Conjunction not_in obj.autonomy_rules) || obj.dv_budget_ms < 5.0
                sev := (cant_evade || w.pc >= 1e-3 || (w.pc <= 0.0 && w.miss_km < 2.0)) ? Risk_Severity.Critical : Risk_Severity.Warning
                push_risk_item(&report, Offline_Risk_Item{
                    severity  = sev,
                    category  = "CONJUNCTION_WARNING",
                    summary   = "High-Pc conjunction warning within forecast lookahead",
                    object_id = obj.id,
                })
            }
        }
    }

    // 3. Per-vehicle environmental, propellant, power, altitude, and autonomy rule scans
    for obj in u.objects {
        if !obj.alive || obj.owner_agency != agency_id { continue }
        if obj.kind != .Player_Probe && obj.kind != .Space_Station && obj.kind != .Artificial_Satellite { continue }

        cfg := effective_autonomy_cfg(obj.autonomy_cfg)
        body := SOLAR_BODIES[obj.orbit.parent]

        // 3a. Low propellant reserve (< 200 m/s)
        if obj.kind != .Space_Station {
            if obj.dv_budget_ms < 200.0 {
                sev := obj.dv_budget_ms < 50.0 ? Risk_Severity.Critical : Risk_Severity.Warning
                push_risk_item(&report, Offline_Risk_Item{
                    severity  = sev,
                    category  = "LOW_PROPELLANT",
                    summary   = "Spacecraft delta-v reserve below 200 m/s safety margin",
                    object_id = obj.id,
                })
            }
        } else {
            has_depot := obj.modules.propellant_depot_kg >= 50.0
            if obj.dv_budget_ms < 200.0 && !has_depot {
                peri_alt := (obj.orbit.e < 1.0 && obj.orbit.a_km > 0.0) ? (kepler_periapsis_km(obj.orbit) - body.radius_km) : 1e9
                low_or_storm := (body.atmo_top_km > 0.0 && peri_alt < cfg.auto_reboost_alt_km + 40.0) || weather.storm_active
                sev := low_or_storm ? Risk_Severity.Warning : Risk_Severity.Advisory
                push_risk_item(&report, Offline_Risk_Item{
                    severity  = sev,
                    category  = "LOW_PROPELLANT",
                    summary   = "Station maneuvering reserve below 200 m/s with empty depot",
                    object_id = obj.id,
                })
            }
        }

        // 3b. Low LEO altitude under active solar storm drag or below reboost ceiling
        if body.atmo_top_km > 0.0 && obj.orbit.e < 1.0 && obj.orbit.a_km > 0.0 {
            peri_alt := kepler_periapsis_km(obj.orbit) - body.radius_km
            if obj.orbit.parent == .Earth && peri_alt < body.atmo_top_km {
                if weather.storm_active && peri_alt < 450.0 {
                    no_fuel := obj.dv_budget_ms < 10.0 && obj.modules.propellant_depot_kg < 50.0
                    sev := (peri_alt < 320.0 || no_fuel) ? Risk_Severity.Critical : Risk_Severity.Warning
                    push_risk_item(&report, Offline_Risk_Item{
                        severity  = sev,
                        category  = "SOLAR_STORM_DRAG",
                        summary   = "Low LEO periapsis exposed to active solar storm drag decay",
                        object_id = obj.id,
                    })
                } else if peri_alt < cfg.auto_reboost_alt_km {
                    sev := peri_alt < 260.0 ? Risk_Severity.Critical : Risk_Severity.Warning
                    push_risk_item(&report, Offline_Risk_Item{
                        severity  = sev,
                        category  = "LOW_ALTITUDE_DRAG",
                        summary   = "Orbital periapsis below safe station-keeping altitude threshold",
                        object_id = obj.id,
                    })
                }
            }
        }

        // 3c. Unshielded craft in Jovian / Van Allen / Saturnian radiation belt
        rad_peak := body.rad_peak_krad_day
        in_belt := false
        if rad_peak > 0.0 && obj.orbit.a_km > 0.0 {
            r_in := body.rad_inner_r * body.radius_km
            r_out := body.rad_outer_r * body.radius_km
            r_peri := kepler_periapsis_km(obj.orbit)
            r_apo := obj.orbit.e < 1.0 ? kepler_apoapsis_km(obj.orbit) : r_out
            in_belt = r_peri <= r_out && r_apo >= r_in
        } else if body.is_moon && SOLAR_BODIES[body.parent].rad_peak_krad_day > 0.0 {
            p_body := SOLAR_BODIES[body.parent]
            rad_peak = p_body.rad_peak_krad_day
            r_in := p_body.rad_inner_r * p_body.radius_km
            r_out := p_body.rad_outer_r * p_body.radius_km
            in_belt = body.orbit.a_km >= r_in && body.orbit.a_km <= r_out
        }

        if in_belt && obj.rad_hardening < 0.50 {
            sev := (rad_peak >= 10.0 || obj.rad_fault || obj.rad_dose_krad >= 0.75 * cfg.max_rad_dose_krad) ? Risk_Severity.Critical : Risk_Severity.Warning
            push_risk_item(&report, Offline_Risk_Item{
                severity  = sev,
                category  = "RADIATION_BELT",
                summary   = "Unshielded spacecraft inside intense planetary radiation belt",
                object_id = obj.id,
            })
        } else if obj.rad_fault || obj.rad_dose_krad >= 0.85 * cfg.max_rad_dose_krad {
            push_risk_item(&report, Offline_Risk_Item{
                severity  = .Critical,
                category  = "RADIATION_DOSE",
                summary   = "Spacecraft radiation dose near or exceeding fault limit",
                object_id = obj.id,
            })
        }

        // 3d. Solar array craft far past Mars (> 3.5 AU)
        if obj.power_source == .Solar_Array {
            pos_helio, _ := kepler_heliocentric_state(obj.orbit, u.now_s)
            dist_au := v3_len(pos_helio) / AU_KM
            apo_au := (obj.orbit.parent == .Sun && obj.orbit.e < 1.0 && obj.orbit.a_km > 0.0) ? (kepler_apoapsis_km(obj.orbit) / AU_KM) : dist_au
            if dist_au > 3.5 || apo_au > 3.5 {
                sev := dist_au >= 4.8 ? Risk_Severity.Critical : Risk_Severity.Warning
                push_risk_item(&report, Offline_Risk_Item{
                    severity  = sev,
                    category  = "SOLAR_POWER_STARVATION",
                    summary   = "Solar-array craft operating beyond 3.5 AU outer-system power limit",
                    object_id = obj.id,
                })
            }
        }

        // 3e. Disabled safe-mode autonomy rule
        if .Auto_Low_Power_Safe_Mode not_in obj.autonomy_rules {
            push_risk_item(&report, Offline_Risk_Item{
                severity  = .Advisory,
                category  = "SAFE_MODE_DISABLED",
                summary   = "Low-power safe-mode autonomy rule is disabled",
                object_id = obj.id,
            })
        }
    }

    return report
}
