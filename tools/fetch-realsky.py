#!/usr/bin/env python3
"""Daily Real-World Sky catalog refresher for Proxmox CT 101 (zero external pip dependencies).
Fetches live CelesTrak GP JSON + NASA/JPL SBDB/CAD NEOs + JWST SE-L2 and atomically writes real-sky.json.
Usage: python3 fetch-realsky.py /var/lib/0rb1t/real-sky.json
"""
import datetime
import json
import math
import os
import sys
import time
import urllib.parse
import urllib.request

MU_EARTH = 398600.4418
AU_KM = 149597870.7
DAY_S = 86400.0
UA = "0RB1T-RealSky/v5 (https://0rb1t.mr-y.dev)"
FETCH_DEADLINE = time.monotonic() + 120.0

ICONIC_NOTES = {
    25544: ("STATION", "International Space Station (Zarya core) — crewed orbital laboratory in LEO (~415 km)."),
    48274: ("STATION", "Tiangong Chinese Space Station (Tianhe core) — crewed modular station in LEO (~390 km)."),
    20580: ("SCIENCE", "Hubble Space Telescope — NASA/ESA optical space observatory operating since 1990."),
    25867: ("SCIENCE", "Chandra X-ray Observatory — high-eccentricity X-ray telescope orbiting well above Van Allen belts."),
    43435: ("SCIENCE", "TESS (Transiting Exoplanet Survey Satellite) — 2:1 lunar-resonant exoplanet hunter."),
    33053: ("SCIENCE", "Fermi Gamma-ray Space Telescope — high-energy astrophysical observatory."),
    28485: ("SCIENCE", "Neil Gehrels Swift Observatory — rapid-response gamma-ray burst observatory."),
    25994: ("SCIENCE", "Terra (EOS AM-1) — flagship Earth observation satellite in Sun-synchronous orbit."),
    27424: ("SCIENCE", "Aqua (EOS PM-1) — Earth water-cycle science satellite in Sun-synchronous orbit."),
    39084: ("SCIENCE", "Landsat 8 — optical & thermal Earth imaging observatory."),
    49260: ("SCIENCE", "Landsat 9 — continuous global land-surface imaging mission."),
    40697: ("SCIENCE", "Sentinel-2A — Copernicus optical Earth-observation spacecraft."),
    41866: ("WEATHER", "GOES-16 (GOES-East) — geostationary weather & solar-monitoring satellite."),
    51850: ("WEATHER", "GOES-18 (GOES-West) — geostationary weather imager over the Pacific."),
    43013: ("WEATHER", "NOAA-20 (JPSS-1) — polar-orbiting operational meteorological satellite."),
    54234: ("WEATHER", "NOAA-21 (JPSS-2) — next-generation polar weather & atmospheric sounder."),
    28654: ("WEATHER", "NOAA-18 — polar-orbiting meteorological observatory."),
    38771: ("WEATHER", "MetOp-B — EUMETSAT Sun-synchronous weather satellite."),
}

ICONIC_SBDB = [
    ("99942", "99942 Apophis", "NEO", "Potentially hazardous Aten NEO making a historic 31,600 km Earth flyby on April 13, 2029."),
    ("101955", "101955 Bennu", "NEO", "Carbonaceous Apollo NEO sampled and returned to Earth by NASA OSIRIS-REx."),
    ("162173", "162173 Ryugu", "NEO", "C-type rubble-pile NEO sampled by JAXA Hayabusa2."),
    ("433", "433 Eros", "NEO", "Large stony Amor near-Earth asteroid orbited and landed on by NEAR Shoemaker."),
    ("16", "16 Psyche", "ASTEROID", "Metal-rich M-type main-belt asteroid (~220 km wide), destination of NASA's Psyche spacecraft."),
    ("4", "4 Vesta", "ASTEROID", "Second-most massive main-belt body, mapped in detail by NASA Dawn."),
    ("25143", "25143 Itokawa", "NEO", "S-type rubble-pile peanut asteroid sampled by JAXA Hayabusa."),
    ("3200", "3200 Phaethon", "NEO", "Active rock-comet Apollo asteroid and parent body of the Geminid meteor shower."),
    ("4179", "4179 Toutatis", "NEO", "Tumbling Apollo potentially hazardous asteroid imaged by Chang'e 2."),
    ("1P", "1P/Halley", "COMET", "Famous short-period comet returning to the inner Solar System every ~75 years (next perihelion 2061)."),
    ("67P", "67P/Churyumov-Gerasimenko", "COMET", "Jupiter-family bilobed comet orbited by ESA Rosetta and landed on by Philae."),
]


def fetch_json(url, timeout=15):
    remaining = FETCH_DEADLINE - time.monotonic()
    if remaining <= 0:
        raise TimeoutError("RealSky total fetch deadline exceeded")
    timeout = min(timeout, remaining)
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def parse_iso_sec(s):
    if not s:
        return int(datetime.datetime.now(datetime.timezone.utc).timestamp())
    clean = s.split(".")[0].rstrip("Z")
    try:
        dt = datetime.datetime.fromisoformat(clean).replace(tzinfo=datetime.timezone.utc)
        return int(dt.timestamp())
    except Exception:
        return int(datetime.datetime.now(datetime.timezone.utc).timestamp())


def gp_to_entry(gp, category, note=""):
    try:
        mm = float(gp["MEAN_MOTION"])
        ecc = float(gp["ECCENTRICITY"])
        inc = float(gp["INCLINATION"])
        lan = float(gp["RA_OF_ASC_NODE"])
        argp = float(gp["ARG_OF_PERICENTER"])
        ma = float(gp["MEAN_ANOMALY"])
        norad = int(gp["NORAD_CAT_ID"])
    except Exception:
        return None
    if not all(math.isfinite(v) for v in (mm, ecc, inc, lan, argp, ma, float(norad))) or mm <= 0 or ecc < 0 or ecc >= 0.99 or inc < 0 or inc > 180 or any(v < 0 or v > 360 for v in (lan, argp, ma)) or norad < 1:
        return None
    n_rad_s = (mm * 2.0 * math.pi) / DAY_S
    a_km = (MU_EARTH / (n_rad_s * n_rad_s)) ** (1.0 / 3.0)
    if not math.isfinite(a_km) or a_km < 6500.0 or a_km > 450000.0:
        return None
    ep_raw = str(gp.get("EPOCH", ""))
    ep_iso = ep_raw.split(".")[0].rstrip("Z") + "Z" if ep_raw else ""
    ep_s = parse_iso_sec(ep_raw)
    return {
        "id": f"NORAD-{norad}",
        "name": str(gp.get("OBJECT_NAME") or f"SAT-{norad}").strip(),
        "category": category,
        "parent": "Earth",
        "norad_id": norad,
        "cospar": str(gp.get("OBJECT_ID") or "").strip(),
        "source": "CelesTrak GP",
        "epoch_utc": ep_iso,
        "epoch_s": ep_s,
        "a_km": round(a_km, 3),
        "e": round(ecc, 7),
        "i_deg": round(inc, 4),
        "lan_deg": round(lan, 4),
        "argp_deg": round(argp, 4),
        "ma_deg": round(ma, 4),
        "mean_motion_rev_day": round(mm, 8),
        "lagrange": "",
        "ca_date": "",
        "ca_dist_au": 0,
        "v_rel_kms": 0,
        "h_mag": 0,
        "pha": False,
        "note": note or f"{category} spacecraft in Earth orbit (NORAD #{norad}).",
    }


def parse_sbdb(sbdb, fallback_label, category, note, cad_extra=None):
    orbit = sbdb.get("orbit") or {}
    elems = orbit.get("elements") or []
    el_map = {}
    for el in elems:
        try:
            el_map[el["name"]] = float(el["value"])
        except Exception:
            pass
    a_au = el_map.get("a")
    ecc = el_map.get("e")
    if a_au is None or ecc is None:
        return None
    numeric = (a_au, ecc, el_map.get("i", 0.0), el_map.get("om", 0.0), el_map.get("w", 0.0), el_map.get("ma", 0.0))
    if not all(math.isfinite(v) for v in numeric) or a_au <= 0 or ecc < 0 or ecc >= 0.995:
        return None
    try:
        epoch_jd = float(orbit.get("epoch") or 2461000.5)
    except (TypeError, ValueError):
        return None
    if not math.isfinite(epoch_jd):
        return None
    a_km = a_au * AU_KM
    if not math.isfinite(a_km) or a_km <= 0:
        return None
    epoch_s = int(round((epoch_jd - 2440587.5) * DAY_S))
    epoch_utc = datetime.datetime.fromtimestamp(epoch_s, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    obj_info = sbdb.get("object") or {}
    des = str(obj_info.get("des") or fallback_label).strip()
    short_name = str(obj_info.get("shortname") or obj_info.get("fullname") or fallback_label).strip()
    h_mag = 0.0
    for p in sbdb.get("phys_par") or []:
        if p.get("name") == "H":
            try:
                h_mag = float(p.get("value"))
            except Exception:
                pass
    if cad_extra and cad_extra.get("h_mag") is not None:
        h_mag = cad_extra["h_mag"]
    if not math.isfinite(h_mag):
        return None
    if cad_extra and not all(math.isfinite(float(cad_extra[k])) for k in ("ca_dist_au", "v_rel_kms")):
        return None
    safe_id = "JPL-" + "".join(ch if ch.isalnum() or ch in "_-" else "_" for ch in des)
    return {
        "id": safe_id,
        "name": short_name,
        "category": category,
        "parent": "Sun",
        "norad_id": 0,
        "cospar": des,
        "source": "NASA/JPL SBDB + CAD" if cad_extra else "NASA/JPL SBDB",
        "epoch_utc": epoch_utc,
        "epoch_s": epoch_s,
        "a_km": round(a_km, 1),
        "e": round(ecc, 7),
        "i_deg": round(el_map.get("i", 0.0), 4),
        "lan_deg": round(el_map.get("om", 0.0), 4),
        "argp_deg": round(el_map.get("w", 0.0), 4),
        "ma_deg": round(el_map.get("ma", 0.0), 4),
        "mean_motion_rev_day": 0,
        "lagrange": "",
        "ca_date": cad_extra["ca_date"] if cad_extra else "",
        "ca_dist_au": round(cad_extra["ca_dist_au"], 5) if cad_extra else 0,
        "v_rel_kms": round(cad_extra["v_rel_kms"], 2) if cad_extra else 0,
        "h_mag": round(h_mag, 2),
        "pha": bool(obj_info.get("pha")),
        "note": note,
    }


def main():
    out_path = sys.argv[1] if len(sys.argv) > 1 else "/var/lib/0rb1t/real-sky.json"
    objects = []
    seen_norad = set()
    seen_jpl = set()

    def add_sat(gp, def_cat, def_note=""):
        try:
            nid = int(gp["NORAD_CAT_ID"])
        except Exception:
            return False
        if nid in seen_norad:
            return False
        cat, note = ICONIC_NOTES.get(nid, (def_cat, def_note))
        entry = gp_to_entry(gp, cat, note)
        if not entry:
            return False
        seen_norad.add(nid)
        objects.append(entry)
        return True

    try:
        stations = fetch_json("https://celestrak.org/NORAD/elements/gp.php?GROUP=stations&FORMAT=json")
        if not isinstance(stations, list) or any(not isinstance(gp, dict) for gp in stations):
            raise ValueError("invalid CelesTrak stations response shape")
        for gp in stations:
            if gp.get("NORAD_CAT_ID") in (25544, 48274):
                add_sat(gp, "STATION")
        cnt = 0
        for gp in stations:
            if cnt >= 4:
                break
            nm = str(gp.get("OBJECT_NAME") or "").upper()
            if any(k in nm for k in ("ISS", "CSS", "CREW DRAGON", "SOYUZ", "SHENZHOU")):
                if add_sat(gp, "STATION"):
                    cnt += 1
    except Exception as e:
        print(f"[realsky] stations warn: {e}", file=sys.stderr)

    try:
        sci = fetch_json("https://celestrak.org/NORAD/elements/gp.php?GROUP=science&FORMAT=json")
        if not isinstance(sci, list) or any(not isinstance(gp, dict) for gp in sci):
            raise ValueError("invalid CelesTrak science response shape")
        for gp in sci:
            if gp.get("NORAD_CAT_ID") in ICONIC_NOTES:
                add_sat(gp, "SCIENCE")
        extra = 0
        for gp in sci:
            if extra >= 8:
                break
            if add_sat(gp, "SCIENCE"):
                extra += 1
    except Exception as e:
        print(f"[realsky] science warn: {e}", file=sys.stderr)

    for nid in (25544, 48274, 20580, 25867, 43435, 33053, 25994, 27424, 39084, 41866, 51850, 43013):
        if nid in seen_norad:
            continue
        try:
            arr = fetch_json(f"https://celestrak.org/NORAD/elements/gp.php?CATNR={nid}&FORMAT=json", 10)
            if not isinstance(arr, list) or any(not isinstance(gp, dict) for gp in arr):
                raise ValueError("invalid CelesTrak catalog response shape")
            if arr:
                add_sat(arr[0], "SCIENCE")
        except Exception:
            pass

    try:
        wx = fetch_json("https://celestrak.org/NORAD/elements/gp.php?GROUP=weather&FORMAT=json")
        if not isinstance(wx, list) or any(not isinstance(gp, dict) for gp in wx):
            raise ValueError("invalid CelesTrak weather response shape")
        for gp in wx:
            if gp.get("NORAD_CAT_ID") in ICONIC_NOTES:
                add_sat(gp, "WEATHER")
        extra = 0
        for gp in wx:
            if extra >= 6:
                break
            nm = str(gp.get("OBJECT_NAME") or "").upper()
            if any(k in nm for k in ("GOES", "NOAA", "METEOSAT", "HIMAWARI")):
                if add_sat(gp, "WEATHER"):
                    extra += 1
    except Exception as e:
        print(f"[realsky] weather warn: {e}", file=sys.stderr)

    try:
        gps = fetch_json("https://celestrak.org/NORAD/elements/gp.php?GROUP=gps-ops&FORMAT=json")
        if not isinstance(gps, list) or any(not isinstance(gp, dict) for gp in gps):
            raise ValueError("invalid CelesTrak gps-ops response shape")
        step = max(1, len(gps) // 8)
        cnt = 0
        for i in range(0, len(gps), step):
            if cnt >= 8:
                break
            if add_sat(gps[i], "NAV", "Operational GPS navigation satellite in 20,200 km Medium Earth Orbit (11h 58m period)."):
                cnt += 1
    except Exception as e:
        print(f"[realsky] gps warn: {e}", file=sys.stderr)

    try:
        geo = fetch_json("https://celestrak.org/NORAD/elements/gp.php?GROUP=geo&FORMAT=json")
        if not isinstance(geo, list) or any(not isinstance(gp, dict) for gp in geo):
            raise ValueError("invalid CelesTrak geo response shape")
        step = max(1, len(geo) // 8)
        cnt = 0
        for i in range(0, len(geo), step):
            if cnt >= 8:
                break
            gp = geo[i]
            if 0.98 < float(gp.get("MEAN_MOTION") or 0) < 1.03:
                if add_sat(gp, "GEO", "Geostationary communications/broadcast satellite at ~35,786 km altitude."):
                    cnt += 1
    except Exception as e:
        print(f"[realsky] geo warn: {e}", file=sys.stderr)

    now_s = int(datetime.datetime.now(datetime.timezone.utc).timestamp())
    now_utc = datetime.datetime.fromtimestamp(now_s, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    objects.append({
        "id": "NORAD-50463",
        "name": "JWST (JAMES WEBB)",
        "category": "L2-OBSERVATORY",
        "parent": "Sun",
        "norad_id": 50463,
        "cospar": "2021-130A",
        "source": "NASA/ESA SE-L2 Ephemeris",
        "epoch_utc": now_utc,
        "epoch_s": now_s,
        "a_km": round(1.01004 * AU_KM, 1),
        "e": 0.0167,
        "i_deg": 0.25,
        "lan_deg": 0.0,
        "argp_deg": 102.94,
        "ma_deg": 100.27,
        "mean_motion_rev_day": 0,
        "lagrange": "SE-L2",
        "ca_date": "",
        "ca_dist_au": 0,
        "v_rel_kms": 0,
        "h_mag": 0,
        "pha": False,
        "note": "James Webb Space Telescope — infrared space observatory in a ~180-day halo orbit around Sun-Earth L2 (~1.5M km anti-solar from Earth).",
    })

    for sstr, label, cat, note in ICONIC_SBDB:
        try:
            sbdb = fetch_json(f"https://ssd-api.jpl.nasa.gov/sbdb.api?sstr={urllib.parse.quote(sstr)}&phys-par=1", 12)
            entry = parse_sbdb(sbdb, label, cat, note)
            if entry and entry["id"] not in seen_jpl:
                seen_jpl.add(entry["id"])
                objects.append(entry)
        except Exception as e:
            print(f"[realsky] sbdb {sstr} warn: {e}", file=sys.stderr)

    try:
        cad = fetch_json("https://ssd-api.jpl.nasa.gov/cad.api?dist-max=0.05&limit=10", 15)
        fields = cad.get("fields") or []
        i_des = fields.index("des")
        i_cd = fields.index("cd")
        i_dist = fields.index("dist")
        i_vrel = fields.index("v_rel")
        i_h = fields.index("h")
        added = 0
        for row in cad.get("data") or []:
            if added >= 8:
                break
            des = str(row[i_des] or "").strip()
            if not des:
                continue
            safe_id = "JPL-" + "".join(ch if ch.isalnum() or ch in "_-" else "_" for ch in des)
            if safe_id in seen_jpl:
                continue
            try:
                sbdb = fetch_json(f"https://ssd-api.jpl.nasa.gov/sbdb.api?sstr={urllib.parse.quote(des)}", 10)
                dist_au = float(row[i_dist] or 0)
                dist_ld = (dist_au * AU_KM) / 384400.0
                v_rel = float(row[i_vrel] or 0)
                cd_str = str(row[i_cd] or "")
                h_mag = float(row[i_h] or 0)
                note = f"Upcoming Earth close approach on {cd_str} UTC at {dist_au:.4f} AU ({dist_ld:.1f} lunar distances), v_rel {v_rel:.1f} km/s."
                entry = parse_sbdb(sbdb, des, "NEO-APPROACH", note, {
                    "ca_date": cd_str, "ca_dist_au": dist_au, "v_rel_kms": v_rel, "h_mag": h_mag,
                })
                if entry:
                    seen_jpl.add(entry["id"])
                    objects.append(entry)
                    added += 1
            except Exception:
                pass
    except Exception as e:
        print(f"[realsky] cad warn: {e}", file=sys.stderr)

    iss = next((o for o in objects if o["norad_id"] == 25544), None)
    if len(objects) < 15 or not iss:
        print(f"Refusing to overwrite {out_path}: fetched only {len(objects)} objects (ISS present={bool(iss)})", file=sys.stderr)
        sys.exit(1)

    payload = {
        "schema": 1,
        "generated_utc": now_utc,
        "generated_s": now_s,
        "sources": ["CelesTrak GP JSON", "NASA/JPL SBDB", "NASA/JPL CNEOS CAD"],
        "research_url": "https://mr-y.dev/research/",
        "count": len(objects),
        "objects": objects,
    }
    if any(not math.isfinite(float(o[k])) for o in objects for k in ("norad_id", "epoch_s", "a_km", "e", "i_deg", "lan_deg", "argp_deg", "ma_deg", "mean_motion_rev_day", "ca_dist_au", "v_rel_kms", "h_mag")):
        raise ValueError("non-finite numeric value in RealSky payload")
    raw = json.dumps(payload, separators=(",", ":"), allow_nan=False) + "\n"
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    tmp = f"{out_path}.tmp.{os.getpid()}"
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write(raw)
    os.chmod(tmp, 0o644)
    os.replace(tmp, out_path)
    print(f"Updated {out_path}: {len(objects)} real-sky objects ({len(raw)} bytes, generated {now_utc})")


if __name__ == "__main__":
    main()
