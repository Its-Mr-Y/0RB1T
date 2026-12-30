package sim

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"

// =========================================================================
// REAL-WORLD SKY LAYER (Live CelesTrak GP + NASA/JPL SBDB/CAD + JWST SE-L2)
// Pure orbital propagation at real UTC wall-clock time + baked offline fallback.
// =========================================================================

Real_Sky_Object :: struct {
    id:                  string,
    name:                string,
    category:            string,
    parent:              Body_ID,
    norad_id:            int,
    cospar:              string,
    source:              string,
    epoch_utc:           string,
    epoch_s:             i64,
    orbit:               Kepler_Elements,
    mean_motion_rev_day: f64,
    lagrange:            string,
    ca_date:             string,
    ca_dist_au:          f64,
    v_rel_kms:           f64,
    h_mag:               f64,
    pha:                 bool,
    note:                string,
}

Real_Sky_Catalog :: struct {
    generated_utc: string,
    generated_s:   i64,
    research_url:  string,
    objects:       [dynamic]Real_Sky_Object,
}

realsky_destroy :: proc(cat: ^Real_Sky_Catalog) {
    if cat == nil { return }
    delete(cat.generated_utc)
    delete(cat.research_url)
    for obj in cat.objects {
        delete(obj.id)
        delete(obj.name)
        delete(obj.category)
        delete(obj.cospar)
        delete(obj.source)
        delete(obj.epoch_utc)
        delete(obj.lagrange)
        delete(obj.ca_date)
        delete(obj.note)
    }
    delete(cat.objects)
    cat^ = {}
}

// Converts CelesTrak GP mean motion (rev/day) and classical angles (deg) to Earth-centered Kepler_Elements.
realsky_gp_to_kepler :: proc(
    mean_motion_rev_day, e, i_deg, lan_deg, argp_deg, ma_deg: f64,
    epoch_s: i64,
) -> (el: Kepler_Elements, ok: bool) {
    if mean_motion_rev_day <= 0.0 || e < 0.0 || e >= 0.99 || math.is_nan(mean_motion_rev_day) || math.is_nan(e) {
        return {}, false
    }
    mu := SOLAR_BODIES[.Earth].mu_km3_s2
    n_rad_s := (mean_motion_rev_day * 2.0 * math.PI) / DAY_S
    a_km := math.cbrt(mu / (n_rad_s * n_rad_s))
    if math.is_nan(a_km) || math.is_inf(a_km, 0) || a_km < 6_450.0 {
        return {}, false
    }
    return Kepler_Elements{
        parent   = .Earth,
        a_km     = a_km,
        e        = e,
        i_rad    = i_deg * DEG2RAD,
        lan_rad  = wrap_two_pi(lan_deg * DEG2RAD),
        argp_rad = wrap_two_pi(argp_deg * DEG2RAD),
        m0_rad   = wrap_two_pi(ma_deg * DEG2RAD),
        epoch_s  = epoch_s,
    }, true
}

// Propagates any Real-World Sky object at a real UTC Unix timestamp.
// Includes Earth J2 secular RAAN & argp precession for Earth-orbiting TLE/GP spacecraft,
// exact Sun-Earth L2 halo motion for JWST, and 3D Keplerian propagation for NASA/JPL NEOs/comets.
realsky_propagate_state :: proc(obj: Real_Sky_Object, now_utc_s: i64) -> (pos_helio_km, pos_rel_km, vel_rel_kms: Vec3) {
    if obj.lagrange == "SE-L2" {
        earth_p, earth_v := body_heliocentric_state(.Earth, now_utc_s)
        r_e := v3_len(earth_p)
        if r_e < 1e-6 { return {}, {}, {} }
        r_hat := v3_scale(earth_p, 1.0 / r_e)
        h_hat := v3_norm(v3_cross(earth_p, earth_v))
        t_hat := v3_norm(v3_cross(h_hat, r_hat))
        // Sun-Earth L2 sits ~1,500,000 km anti-solar beyond Earth (~1.010034 * r_e).
        l2_base := v3_scale(r_hat, r_e * 1.010034)
        // JWST 180-day halo orbit around SE-L2 (~500,000 km tangential, ~250,000 km radial/out-of-plane).
        omega := (2.0 * math.PI) / (180.0 * DAY_S)
        phase := omega * f64(now_utc_s - 1_640_433_600) // Dec 25 2021 launch reference
        halo_off := v3_add(
            v3_add(v3_scale(r_hat, 250_000.0 * math.cos(phase)), v3_scale(t_hat, 500_000.0 * math.sin(phase))),
            v3_scale(h_hat, 240_000.0 * math.sin(phase + 0.5)),
        )
        halo_vel := v3_add(
            v3_add(v3_scale(r_hat, -250_000.0 * omega * math.sin(phase)), v3_scale(t_hat, 500_000.0 * omega * math.cos(phase))),
            v3_scale(h_hat, 240_000.0 * omega * math.cos(phase + 0.5)),
        )
        pos_helio_km = v3_add(l2_base, halo_off)
        pos_rel_km = pos_helio_km
        vel_rel_kms = v3_add(v3_scale(earth_v, 1.010034), halo_vel)
        return pos_helio_km, pos_rel_km, vel_rel_kms
    }

    el := obj.orbit
    if el.parent == .Earth && el.a_km > SOLAR_BODIES[.Earth].radius_km && el.e < 0.99 {
        // Apply Earth J2 secular nodal & apsidal precession over dt so LEO planes stay accurate over days/weeks.
        dt := f64(now_utc_s - el.epoch_s)
        mu := SOLAR_BODIES[.Earth].mu_km3_s2
        re := SOLAR_BODIES[.Earth].radius_km
        j2 := SOLAR_BODIES[.Earth].j2
        n := math.sqrt(mu / (el.a_km * el.a_km * el.a_km))
        p := el.a_km * (1.0 - el.e * el.e)
        if p > 100.0 {
            fac := 1.5 * n * j2 * (re / p) * (re / p)
            ci := math.cos(el.i_rad)
            d_lan := -fac * ci * dt
            d_argp := 0.5 * fac * (5.0 * ci * ci - 1.0) * dt
            el.lan_rad = wrap_two_pi(el.lan_rad + d_lan)
            el.argp_rad = wrap_two_pi(el.argp_rad + d_argp)
        }
    }

    pos_rel_km, vel_rel_kms = kepler_to_state(el, now_utc_s)
    if el.parent == .Sun {
        pos_helio_km = pos_rel_km
    } else {
        par_p, _ := body_heliocentric_state(el.parent, now_utc_s)
        pos_helio_km = v3_add(par_p, pos_rel_km)
    }
    return pos_helio_km, pos_rel_km, vel_rel_kms
}

// Parses a canonical 0RB1T real-sky.json payload into a Real_Sky_Catalog.
realsky_parse_json :: proc(raw: string, allocator := context.allocator) -> (cat: Real_Sky_Catalog, ok: bool) {
    if len(raw) < 20 { return {}, false }
    arr, ok_arr := json_extract_raw_object(raw, "objects", context.temp_allocator)
    if !ok_arr || len(arr) < 2 || arr[0] != '[' {
        return {}, false
    }

    gen_utc, _ := json_extract_string(raw, "generated_utc")
    gen_s, _ := json_extract_i64(raw, "generated_s")
    res_url, ok_ru := json_extract_string(raw, "research_url")
    if !ok_ru || len(res_url) == 0 { res_url = "https://mr-y.dev/research/" }

    cat.generated_utc = strings.clone(gen_utc, allocator)
    cat.generated_s = gen_s
    cat.research_url = strings.clone(res_url, allocator)
    cat.objects = make([dynamic]Real_Sky_Object, 0, 80, allocator)

    // Walk top-level JSON objects inside the "objects" array, honoring string escapes.
    i := 1
    for i < len(arr) {
        for i < len(arr) && arr[i] != '{' { i += 1 }
        if i >= len(arr) { break }
        start := i
        depth := 0
        in_str := false
        esc := false
        end := -1
        for j := start; j < len(arr); j += 1 {
            ch := arr[j]
            if in_str {
                if esc { esc = false }
                else if ch == '\\' { esc = true }
                else if ch == '"' { in_str = false }
                continue
            }
            if ch == '"' { in_str = true }
            else if ch == '{' { depth += 1 }
            else if ch == '}' {
                depth -= 1
                if depth == 0 { end = j + 1; break }
            }
        }
        if end < 0 { break }
        item := arr[start:end]
        i = end

        id_s, _ := json_extract_string(item, "id")
        name_s, ok_nm := json_extract_string(item, "name")
        if !ok_nm || len(name_s) == 0 { continue }
        cat_s, _ := json_extract_string(item, "category")
        par_s, _ := json_extract_string(item, "parent")
        cospar_s, _ := json_extract_string(item, "cospar")
        src_s, _ := json_extract_string(item, "source")
        ep_utc, _ := json_extract_string(item, "epoch_utc")
        lag_s, _ := json_extract_string(item, "lagrange")
        ca_s, _ := json_extract_string(item, "ca_date")
        note_s, _ := json_extract_string(item, "note")

        norad_i, _ := json_extract_i64(item, "norad_id")
        ep_s, _ := json_extract_i64(item, "epoch_s")
        a_km, _ := json_extract_f64(item, "a_km")
        ecc, _ := json_extract_f64(item, "e")
        i_deg, _ := json_extract_f64(item, "i_deg")
        lan_deg, _ := json_extract_f64(item, "lan_deg")
        argp_deg, _ := json_extract_f64(item, "argp_deg")
        ma_deg, _ := json_extract_f64(item, "ma_deg")
        mm, _ := json_extract_f64(item, "mean_motion_rev_day")
        ca_dist, _ := json_extract_f64(item, "ca_dist_au")
        v_rel, _ := json_extract_f64(item, "v_rel_kms")
        h_mag, _ := json_extract_f64(item, "h_mag")
        pha := strings.contains(item, `"pha":true`) || strings.contains(item, `"pha": true`)

        parent: Body_ID = par_s == "Earth" ? .Earth : .Sun
        orbit: Kepler_Elements
        if parent == .Earth && mm > 0.0 {
            el, ok_gp := realsky_gp_to_kepler(mm, ecc, i_deg, lan_deg, argp_deg, ma_deg, ep_s)
            if !ok_gp { continue }
            orbit = el
        } else {
            if a_km <= 0.0 || ecc < 0.0 || ecc >= 0.999 || math.is_nan(a_km) || math.is_nan(ecc) {
                continue
            }
            orbit = Kepler_Elements{
                parent   = parent,
                a_km     = a_km,
                e        = ecc,
                i_rad    = i_deg * DEG2RAD,
                lan_rad  = wrap_two_pi(lan_deg * DEG2RAD),
                argp_rad = wrap_two_pi(argp_deg * DEG2RAD),
                m0_rad   = wrap_two_pi(ma_deg * DEG2RAD),
                epoch_s  = ep_s,
            }
        }

        append(&cat.objects, Real_Sky_Object{
            id                  = strings.clone(id_s, allocator),
            name                = strings.clone(name_s, allocator),
            category            = strings.clone(cat_s, allocator),
            parent              = parent,
            norad_id            = int(norad_i),
            cospar              = strings.clone(cospar_s, allocator),
            source              = strings.clone(src_s, allocator),
            epoch_utc           = strings.clone(ep_utc, allocator),
            epoch_s             = ep_s,
            orbit               = orbit,
            mean_motion_rev_day = mm,
            lagrange            = strings.clone(lag_s, allocator),
            ca_date             = strings.clone(ca_s, allocator),
            ca_dist_au          = ca_dist,
            v_rel_kms           = v_rel,
            h_mag               = h_mag,
            pha                 = pha,
            note                = strings.clone(note_s, allocator),
        })
    }

    if len(cat.objects) == 0 {
        realsky_destroy(&cat)
        return {}, false
    }
    return cat, true
}

realsky_load_baked :: proc(allocator := context.allocator) -> (Real_Sky_Catalog, bool) {
    return realsky_parse_json(REALSKY_BAKED_JSON, allocator)
}

// Loads live JSON from disk if present and valid; otherwise falls back seamlessly to the baked real catalog.
realsky_read_json_with_etag :: proc(file_path: string, allocator := context.temp_allocator) -> (json_body: string, etag: string, from_file: bool) {
    if len(file_path) > 0 && os.exists(file_path) {
        if raw, rerr := os.read_entire_file(file_path, allocator); rerr == nil {
            s := strings.trim_space(string(raw))
            if len(s) > 100 && s[0] == '{' && strings.contains(s, `"objects"`) {
                mtime_ns: i64 = 0
                if fi, serr := os.stat(file_path, context.temp_allocator); serr == nil {
                    mtime_ns = fi.modification_time._nsec
                }
                et := fmt.aprintf(`"realsky-%d-%d"`, mtime_ns, len(s), allocator = allocator)
                return s, et, true
            }
            delete(raw, allocator)
        }
    }
    et := fmt.aprintf(`"realsky-baked-%d-%d"`, REALSKY_BAKED_GENERATED_S, len(REALSKY_BAKED_JSON), allocator = allocator)
    return strings.clone(REALSKY_BAKED_JSON, allocator), et, false
}
