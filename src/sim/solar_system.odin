package sim

import "core:math"

AU_KM   :: 149_597_870.7
C_KM_S  :: 299_792.458
G0_M_S2 :: 9.80665
GRAV_CONST_SI :: 6.67430e-11
DAY_S   :: 86_400.0
DEG2RAD :: math.PI / 180.0
RAD2DEG :: 180.0 / math.PI

Vec3 :: [3]f64

v3_add :: proc(a, b: Vec3) -> Vec3 { return {a.x + b.x, a.y + b.y, a.z + b.z} }
v3_sub :: proc(a, b: Vec3) -> Vec3 { return {a.x - b.x, a.y - b.y, a.z - b.z} }
v3_scale :: proc(a: Vec3, s: f64) -> Vec3 { return {a.x * s, a.y * s, a.z * s} }
v3_dot :: proc(a, b: Vec3) -> f64 { return a.x*b.x + a.y*b.y + a.z*b.z }
v3_cross :: proc(a, b: Vec3) -> Vec3 {
    return {
        a.y*b.z - a.z*b.y,
        a.z*b.x - a.x*b.z,
        a.x*b.y - a.y*b.x,
    }
}
v3_len :: proc(a: Vec3) -> f64 { return math.sqrt(v3_dot(a, a)) }
v3_dist :: proc(a, b: Vec3) -> f64 { return v3_len(v3_sub(a, b)) }
v3_norm :: proc(a: Vec3) -> Vec3 {
    l := v3_len(a)
    if l < 1e-12 { return {1, 0, 0} }
    return v3_scale(a, 1.0 / l)
}

Body_ID :: enum {
    Sun,
    Mercury,
    Venus,
    Earth,
    Moon,
    Mars,
    Phobos,
    Deimos,
    Ceres,
    Jupiter,
    Io,
    Europa,
    Ganymede,
    Callisto,
    Saturn,
    Titan,
    Enceladus,
    Uranus,
    Neptune,
}

Kepler_Elements :: struct {
    parent:   Body_ID,
    a_km:     f64, // Semi-major axis (>0 elliptical, <0 hyperbolic)
    e:        f64, // Eccentricity (>= 0)
    i_rad:    f64, // Inclination
    lan_rad:  f64, // Longitude of ascending node (Omega)
    argp_rad: f64, // Argument of periapsis (omega)
    m0_rad:   f64, // Mean anomaly at epoch_s
    epoch_s:  i64, // Reference Unix timestamp
}

Celestial_Body :: struct {
    id:               Body_ID,
    name:             string,
    parent:           Body_ID,
    mu_km3_s2:        f64,
    radius_km:        f64,
    soi_km:           f64,
    orbit:            Kepler_Elements,
    is_moon:          bool,
    // Extended real-world physical properties:
    j2:               f64, // Oblateness zonal harmonic J2
    atmo_top_km:      f64, // Sensible atmosphere ceiling altitude (km); 0 = airless
    atmo_scale_km:    f64, // Exponential scale height H (km)
    atmo_rho0_kg_m3:  f64, // Surface/reference atmospheric density (kg/m^3)
    rot_period_s:     f64, // Sidereal rotation period (seconds; negative = retrograde)
    rad_inner_r:      f64, // Inner radiation belt radius (multiples of body radius)
    rad_outer_r:      f64, // Outer radiation belt radius (multiples of body radius)
    rad_peak_krad_day: f64, // Unshielded peak dose rate (krad/day)
}

// Reference J2000-inspired Solar System table (epoch = 1700000000 for clean alignment).
SOLAR_EPOCH :: i64(1700000000)

SOLAR_BODIES := [Body_ID]Celestial_Body{
    .Sun = {
        id = .Sun, name = "Sun", parent = .Sun,
        mu_km3_s2 = 1.3271244e11, radius_km = 696_340.0, soi_km = 1e13,
        j2 = 2.0e-7, rot_period_s = 2_192_832.0,
    },
    .Mercury = {
        id = .Mercury, name = "Mercury", parent = .Sun,
        mu_km3_s2 = 22_032.0, radius_km = 2_439.7, soi_km = 112_000.0,
        orbit = {.Sun, 0.3871 * AU_KM, 0.2056, 7.00 * DEG2RAD, 48.33 * DEG2RAD, 29.12 * DEG2RAD, 3.05, SOLAR_EPOCH},
        j2 = 5.03e-5, rot_period_s = 5_067_014.0,
    },
    .Venus = {
        id = .Venus, name = "Venus", parent = .Sun,
        mu_km3_s2 = 324_859.0, radius_km = 6_051.8, soi_km = 616_000.0,
        orbit = {.Sun, 0.7233 * AU_KM, 0.0068, 3.39 * DEG2RAD, 76.68 * DEG2RAD, 54.88 * DEG2RAD, 0.87, SOLAR_EPOCH},
        j2 = 4.458e-6, atmo_top_km = 250.0, atmo_scale_km = 15.9, atmo_rho0_kg_m3 = 65.0, rot_period_s = -20_996_798.0,
    },
    .Earth = {
        id = .Earth, name = "Earth", parent = .Sun,
        mu_km3_s2 = 398_600.4418, radius_km = 6_371.0, soi_km = 924_600.0,
        orbit = {.Sun, 1.0000 * AU_KM, 0.0167, 0.00 * DEG2RAD, 0.00 * DEG2RAD, 102.94 * DEG2RAD, 1.75, SOLAR_EPOCH},
        j2 = 1.08262668e-3, atmo_top_km = 1_000.0, atmo_scale_km = 8.5, atmo_rho0_kg_m3 = 1.225,
        rot_period_s = 86_164.0905, rad_inner_r = 1.25, rad_outer_r = 6.5, rad_peak_krad_day = 0.85,
    },
    .Moon = {
        id = .Moon, name = "Luna", parent = .Earth, is_moon = true,
        mu_km3_s2 = 4_902.8001, radius_km = 1_737.4, soi_km = 66_180.0,
        orbit = {.Earth, 384_400.0, 0.0549, 5.145 * DEG2RAD, 125.08 * DEG2RAD, 318.15 * DEG2RAD, 0.42, SOLAR_EPOCH},
        j2 = 2.027e-4, rot_period_s = 2_360_591.5,
    },
    .Mars = {
        id = .Mars, name = "Mars", parent = .Sun,
        mu_km3_s2 = 42_828.37, radius_km = 3_389.5, soi_km = 577_200.0,
        orbit = {.Sun, 1.5237 * AU_KM, 0.0934, 1.85 * DEG2RAD, 49.56 * DEG2RAD, 286.50 * DEG2RAD, 0.34, SOLAR_EPOCH},
        j2 = 1.96045e-3, atmo_top_km = 220.0, atmo_scale_km = 11.1, atmo_rho0_kg_m3 = 0.020,
        rot_period_s = 88_642.66,
    },
    .Phobos = {
        id = .Phobos, name = "Phobos", parent = .Mars, is_moon = true,
        mu_km3_s2 = 0.00071, radius_km = 11.27, soi_km = 20.0,
        orbit = {.Mars, 9_376.0, 0.0151, 1.09 * DEG2RAD, 0.0, 0.0, 1.10, SOLAR_EPOCH},
        rot_period_s = 27_553.0,
    },
    .Deimos = {
        id = .Deimos, name = "Deimos", parent = .Mars, is_moon = true,
        mu_km3_s2 = 0.000096, radius_km = 6.2, soi_km = 25.0,
        orbit = {.Mars, 23_463.0, 0.0003, 0.93 * DEG2RAD, 0.0, 0.0, 2.40, SOLAR_EPOCH},
        rot_period_s = 109_075.0,
    },
    .Ceres = {
        id = .Ceres, name = "1 Ceres", parent = .Sun,
        mu_km3_s2 = 62.63, radius_km = 469.7, soi_km = 28_000.0,
        orbit = {.Sun, 2.7675 * AU_KM, 0.0758, 10.59 * DEG2RAD, 80.33 * DEG2RAD, 73.60 * DEG2RAD, 1.35, SOLAR_EPOCH},
        j2 = 2.4e-2, rot_period_s = 32_667.0,
    },
    .Jupiter = {
        id = .Jupiter, name = "Jupiter", parent = .Sun,
        mu_km3_s2 = 126_686_534.0, radius_km = 69_911.0, soi_km = 48_200_000.0,
        orbit = {.Sun, 5.2044 * AU_KM, 0.0489, 1.30 * DEG2RAD, 100.46 * DEG2RAD, 273.87 * DEG2RAD, 0.35, SOLAR_EPOCH},
        j2 = 1.4736e-2, atmo_top_km = 1_200.0, atmo_scale_km = 27.0, atmo_rho0_kg_m3 = 0.16,
        rot_period_s = 35_730.0, rad_inner_r = 1.5, rad_outer_r = 16.0, rad_peak_krad_day = 28.0,
    },
    .Io = {
        id = .Io, name = "Io", parent = .Jupiter, is_moon = true,
        mu_km3_s2 = 5_959.9, radius_km = 1_821.6, soi_km = 7_800.0,
        orbit = {.Jupiter, 421_700.0, 0.0041, 0.05 * DEG2RAD, 0.0, 0.0, 0.50, SOLAR_EPOCH},
        rot_period_s = 152_853.5,
    },
    .Europa = {
        id = .Europa, name = "Europa", parent = .Jupiter, is_moon = true,
        mu_km3_s2 = 3_202.7, radius_km = 1_560.8, soi_km = 10_200.0,
        orbit = {.Jupiter, 671_034.0, 0.0090, 0.47 * DEG2RAD, 0.0, 0.0, 1.90, SOLAR_EPOCH},
        rot_period_s = 306_822.0,
    },
    .Ganymede = {
        id = .Ganymede, name = "Ganymede", parent = .Jupiter, is_moon = true,
        mu_km3_s2 = 9_887.8, radius_km = 2_634.1, soi_km = 24_600.0,
        orbit = {.Jupiter, 1_070_412.0, 0.0013, 0.20 * DEG2RAD, 0.0, 0.0, 3.80, SOLAR_EPOCH},
        rot_period_s = 618_153.4,
    },
    .Callisto = {
        id = .Callisto, name = "Callisto", parent = .Jupiter, is_moon = true,
        mu_km3_s2 = 7_179.3, radius_km = 2_410.3, soi_km = 38_700.0,
        orbit = {.Jupiter, 1_882_709.0, 0.0074, 0.19 * DEG2RAD, 0.0, 0.0, 5.10, SOLAR_EPOCH},
        rot_period_s = 1_441_931.2,
    },
    .Saturn = {
        id = .Saturn, name = "Saturn", parent = .Sun,
        mu_km3_s2 = 37_931_187.0, radius_km = 58_232.0, soi_km = 54_600_000.0,
        orbit = {.Sun, 9.5826 * AU_KM, 0.0565, 2.49 * DEG2RAD, 113.67 * DEG2RAD, 339.39 * DEG2RAD, 5.53, SOLAR_EPOCH},
        j2 = 1.6298e-2, atmo_top_km = 1_500.0, atmo_scale_km = 59.5, atmo_rho0_kg_m3 = 0.19,
        rot_period_s = 38_052.0, rad_inner_r = 2.0, rad_outer_r = 10.0, rad_peak_krad_day = 2.5,
    },
    .Titan = {
        id = .Titan, name = "Titan", parent = .Saturn, is_moon = true,
        mu_km3_s2 = 8_978.1, radius_km = 2_574.7, soi_km = 44_300.0,
        orbit = {.Saturn, 1_221_870.0, 0.0288, 0.35 * DEG2RAD, 0.0, 0.0, 1.20, SOLAR_EPOCH},
        atmo_top_km = 600.0, atmo_scale_km = 21.0, atmo_rho0_kg_m3 = 5.3, rot_period_s = 1_377_648.0,
    },
    .Enceladus = {
        id = .Enceladus, name = "Enceladus", parent = .Saturn, is_moon = true,
        mu_km3_s2 = 7.20, radius_km = 252.1, soi_km = 520.0,
        orbit = {.Saturn, 237_948.0, 0.0047, 0.02 * DEG2RAD, 0.0, 0.0, 2.80, SOLAR_EPOCH},
        rot_period_s = 118_386.8,
    },
    .Uranus = {
        id = .Uranus, name = "Uranus", parent = .Sun,
        mu_km3_s2 = 5_793_939.0, radius_km = 25_362.0, soi_km = 51_800_000.0,
        orbit = {.Sun, 19.201 * AU_KM, 0.0457, 0.77 * DEG2RAD, 74.00 * DEG2RAD, 96.99 * DEG2RAD, 2.48, SOLAR_EPOCH},
        j2 = 3.343e-3, atmo_top_km = 900.0, atmo_scale_km = 27.7, atmo_rho0_kg_m3 = 0.42, rot_period_s = -62_064.0,
    },
    .Neptune = {
        id = .Neptune, name = "Neptune", parent = .Sun,
        mu_km3_s2 = 6_836_529.0, radius_km = 24_622.0, soi_km = 86_600_000.0,
        orbit = {.Sun, 30.047 * AU_KM, 0.0113, 1.77 * DEG2RAD, 131.78 * DEG2RAD, 276.34 * DEG2RAD, 4.47, SOLAR_EPOCH},
        j2 = 3.411e-3, atmo_top_km = 900.0, atmo_scale_km = 19.7, atmo_rho0_kg_m3 = 0.45, rot_period_s = 57_996.0,
    },
}

body_mu :: proc(id: Body_ID) -> f64 {
    return SOLAR_BODIES[id].mu_km3_s2
}

kepler_period_s :: proc(el: Kepler_Elements) -> f64 {
    if el.e >= 1.0 || el.a_km <= 0.0 { return 0.0 }
    mu := body_mu(el.parent)
    return 2.0 * math.PI * math.sqrt((el.a_km * el.a_km * el.a_km) / mu)
}

kepler_periapsis_km :: proc(el: Kepler_Elements) -> f64 {
    if el.e < 1.0 { return el.a_km * (1.0 - el.e) }
    return math.abs(el.a_km) * (el.e - 1.0)
}

kepler_apoapsis_km :: proc(el: Kepler_Elements) -> f64 {
    if el.e >= 1.0 { return math.inf_f64(1) }
    return el.a_km * (1.0 + el.e)
}

wrap_two_pi :: proc(rad: f64) -> f64 {
    r := math.mod(rad, 2.0 * math.PI)
    if r < 0.0 { r += 2.0 * math.PI }
    return r
}

// Solves Kepler's equation for elliptical (e < 1) and hyperbolic (e > 1) orbits.
solve_kepler_elliptical :: proc(M_rad, e: f64) -> f64 {
    M := wrap_two_pi(M_rad)
    E := e < 0.8 ? M : math.PI
    for _ in 0..<24 {
        f := E - e * math.sin(E) - M
        fp := 1.0 - e * math.cos(E)
        dE := f / fp
        E -= dE
        if math.abs(dE) < 1e-11 { break }
    }
    return E
}

solve_kepler_hyperbolic :: proc(M_rad, e: f64) -> f64 {
    H := math.asinh(M_rad / max(e, 1.0001))
    for _ in 0..<32 {
        sh := math.sinh(H)
        ch := math.cosh(H)
        f := e * sh - H - M_rad
        fp := e * ch - 1.0
        dH := f / fp
        H -= dH
        if math.abs(dH) < 1e-11 { break }
    }
    return H
}

// Analytical O(1) 3D Keplerian propagation at any timestamp (relative to parent body).
kepler_to_state :: proc(el: Kepler_Elements, now_s: i64) -> (pos_km, vel_kms: Vec3) {
    mu := body_mu(el.parent)
    dt := f64(now_s - el.epoch_s)
    abs_a := math.abs(el.a_km)
    if abs_a < 1e-6 || mu <= 0.0 { return {}, {} }

    n := math.sqrt(mu / (abs_a * abs_a * abs_a))
    M := el.m0_rad + n * dt

    x_pf, y_pf, vx_pf, vy_pf: f64
    if el.e < 1.0 {
        E := solve_kepler_elliptical(M, el.e)
        cosE := math.cos(E)
        sinE := math.sin(E)
        sqrt1me2 := math.sqrt(max(0.0, 1.0 - el.e * el.e))
        r := abs_a * (1.0 - el.e * cosE)
        x_pf = abs_a * (cosE - el.e)
        y_pf = abs_a * sqrt1me2 * sinE
        vfac := math.sqrt(mu * abs_a) / max(r, 1e-6)
        vx_pf = -vfac * sinE
        vy_pf =  vfac * sqrt1me2 * cosE
    } else {
        H := solve_kepler_hyperbolic(M, el.e)
        coshH := math.cosh(H)
        sinhH := math.sinh(H)
        sqrte2m1 := math.sqrt(max(1e-9, el.e * el.e - 1.0))
        r := abs_a * (el.e * coshH - 1.0)
        x_pf = abs_a * (el.e - coshH)
        y_pf = abs_a * sqrte2m1 * sinhH
        vfac := math.sqrt(mu * abs_a) / max(r, 1e-6)
        vx_pf = -vfac * sinhH
        vy_pf =  vfac * sqrte2m1 * coshH
    }

    // 3-1-3 rotation from perifocal frame to parent-centered inertial frame.
    cO := math.cos(el.lan_rad)
    sO := math.sin(el.lan_rad)
    cw := math.cos(el.argp_rad)
    sw := math.sin(el.argp_rad)
    ci := math.cos(el.i_rad)
    si := math.sin(el.i_rad)

    P := Vec3{cO*cw - sO*sw*ci, sO*cw + cO*sw*ci, sw*si}
    Q := Vec3{-cO*sw - sO*cw*ci, -sO*sw + cO*cw*ci, cw*si}

    pos_km  = v3_add(v3_scale(P, x_pf),  v3_scale(Q, y_pf))
    vel_kms = v3_add(v3_scale(P, vx_pf), v3_scale(Q, vy_pf))
    return pos_km, vel_kms
}

// Converts any 3D state vector (pos_km, vel_kms) back into exact Keplerian elements
// after an impulse burn, gravitational encounter deflection, or debris fragmentation!
state_to_kepler :: proc(parent: Body_ID, pos_km, vel_kms: Vec3, epoch_s: i64) -> Kepler_Elements {
    mu := body_mu(parent)
    r := v3_len(pos_km)
    v := v3_len(vel_kms)
    if r < 1e-6 || mu <= 0.0 {
        return Kepler_Elements{parent = parent, a_km = 7000.0, epoch_s = epoch_s}
    }

    h := v3_cross(pos_km, vel_kms)
    h_mag := v3_len(h)
    k_hat := Vec3{0, 0, 1}
    n_vec := v3_cross(k_hat, h)
    n_mag := v3_len(n_vec)

    e_vec := v3_sub(v3_scale(v3_cross(vel_kms, h), 1.0 / mu), v3_scale(pos_km, 1.0 / r))
    e := v3_len(e_vec)

    energy := 0.5 * v * v - mu / r
    a_km := math.abs(energy) > 1e-12 ? -mu / (2.0 * energy) : 1e12
    if math.abs(1.0 - e) < 1e-6 {
        e = energy >= 0.0 ? 1.0 + 1e-6 : 1.0 - 1e-6
        a_km = energy >= 0.0 ? -max(r * 1e6, 1e6) : max(r * 1e6, 1e6)
    }

    i_rad := h_mag > 1e-12 ? math.acos(clamp(h.z / h_mag, -1.0, 1.0)) : 0.0

    lan_rad := 0.0
    if n_mag > 1e-9 {
        lan_rad = math.acos(clamp(n_vec.x / n_mag, -1.0, 1.0))
        if n_vec.y < 0.0 { lan_rad = 2.0 * math.PI - lan_rad }
    }

    argp_rad := 0.0
    if e > 1e-7 {
        if n_mag > 1e-9 {
            argp_rad = math.acos(clamp(v3_dot(n_vec, e_vec) / (n_mag * e), -1.0, 1.0))
            if e_vec.z < 0.0 { argp_rad = 2.0 * math.PI - argp_rad }
        } else {
            argp_rad = math.atan2(e_vec.y, e_vec.x)
            if h.z < 0.0 { argp_rad = -argp_rad }
            argp_rad = wrap_two_pi(argp_rad)
        }
    }

    nu := 0.0
    if e > 1e-7 {
        nu = math.acos(clamp(v3_dot(e_vec, pos_km) / (e * r), -1.0, 1.0))
        if v3_dot(pos_km, vel_kms) < 0.0 { nu = 2.0 * math.PI - nu }
    } else if n_mag > 1e-9 {
        nu = math.acos(clamp(v3_dot(n_vec, pos_km) / (n_mag * r), -1.0, 1.0))
        if pos_km.z < 0.0 { nu = 2.0 * math.PI - nu }
    } else {
        nu = wrap_two_pi(math.atan2(pos_km.y, pos_km.x))
        if h.z < 0.0 { nu = wrap_two_pi(2.0 * math.PI - nu) }
    }

    m0_rad := 0.0
    if e < 1.0 {
        cos_nu := math.cos(nu)
        sin_nu := math.sin(nu)
        sqrt1me2 := math.sqrt(max(0.0, 1.0 - e * e))
        E := math.atan2(sqrt1me2 * sin_nu, e + cos_nu)
        m0_rad = wrap_two_pi(E - e * math.sin(E))
    } else {
        cos_nu := math.cos(nu)
        sin_nu := math.sin(nu)
        sqrte2m1 := math.sqrt(max(1e-9, e * e - 1.0))
        tanh_half := math.tan(nu * 0.5) * math.sqrt((e - 1.0) / (e + 1.0))
        H: f64
        if math.abs(tanh_half) < 0.999999 {
            H = 2.0 * math.atanh(tanh_half)
        } else {
            H = math.asinh((sqrte2m1 * sin_nu) / max(1e-9, 1.0 + e * cos_nu))
        }
        m0_rad = e * math.sinh(H) - H
    }

    return Kepler_Elements{
        parent   = parent,
        a_km     = a_km,
        e        = e,
        i_rad    = i_rad,
        lan_rad  = wrap_two_pi(lan_rad),
        argp_rad = wrap_two_pi(argp_rad),
        m0_rad   = m0_rad,
        epoch_s  = epoch_s,
    }
}

// Heliocentric state of any Solar System body (walks parent hierarchy cleanly).
body_heliocentric_state :: proc(id: Body_ID, now_s: i64) -> (pos_km, vel_kms: Vec3) {
    if id == .Sun { return {}, {} }
    b := SOLAR_BODIES[id]
    rel_p, rel_v := kepler_to_state(b.orbit, now_s)
    if b.parent == .Sun {
        return rel_p, rel_v
    }
    par_p, par_v := body_heliocentric_state(b.parent, now_s)
    return v3_add(par_p, rel_p), v3_add(par_v, rel_v)
}

kepler_heliocentric_state :: proc(el: Kepler_Elements, now_s: i64) -> (pos_km, vel_kms: Vec3) {
    rel_p, rel_v := kepler_to_state(el, now_s)
    if el.parent == .Sun {
        return rel_p, rel_v
    }
    par_p, par_v := body_heliocentric_state(el.parent, now_s)
    return v3_add(par_p, rel_p), v3_add(par_v, rel_v)
}

light_time_seconds :: proc(p1_km, p2_km: Vec3) -> f64 {
    return v3_dist(p1_km, p2_km) / C_KM_S
}

tsiolkovsky_dv_ms :: proc(isp_s, wet_kg, dry_kg: f64) -> f64 {
    if isp_s <= 0 || dry_kg <= 0 || wet_kg <= dry_kg { return 0.0 }
    return isp_s * G0_M_S2 * math.ln(wet_kg / dry_kg)
}

Transfer_Plan :: struct {
    parent:          Body_ID,
    r1_km:           f64,
    r2_km:           f64,
    dv1_ms:          f64,
    dv2_ms:          f64,
    total_dv_ms:     f64,
    transfer_time_s: f64,
    transfer_a_km:   f64,
    transfer_e:      f64,
}

// Hohmann transfer between coplanar circular radii r1_km -> r2_km around `parent`.
plan_hohmann_transfer :: proc(parent: Body_ID, r1_km, r2_km: f64) -> Transfer_Plan {
    mu := body_mu(parent)
    if r1_km <= 0 || r2_km <= 0 || mu <= 0 { return {} }
    a_t := 0.5 * (r1_km + r2_km)
    e_t := math.abs(r2_km - r1_km) / (r1_km + r2_km)
    v1_circ := math.sqrt(mu / r1_km)
    v2_circ := math.sqrt(mu / r2_km)
    v1_trans := math.sqrt(mu * (2.0 / r1_km - 1.0 / a_t))
    v2_trans := math.sqrt(mu * (2.0 / r2_km - 1.0 / a_t))
    dv1 := math.abs(v1_trans - v1_circ) * 1000.0
    dv2 := math.abs(v2_circ - v2_trans) * 1000.0
    tof := math.PI * math.sqrt((a_t * a_t * a_t) / mu)
    return Transfer_Plan{
        parent          = parent,
        r1_km           = r1_km,
        r2_km           = r2_km,
        dv1_ms          = dv1,
        dv2_ms          = dv2,
        total_dv_ms     = dv1 + dv2,
        transfer_time_s = tof,
        transfer_a_km   = a_t,
        transfer_e      = e_t,
    }
}
