// 0RB1T — Public Spacecraft Callsign & Profanity Filter
// Mirrors `src/sim/profanity.odin` so the Launch Bay naming box gives instant feedback
// before the authoritative Odin WASM / Shared Sky server check runs.

const PROFANE_WORDS = new Set([
  "anal", "anus", "arse", "arsehole", "ass", "asshat", "asshole", "asswipe",
  "bastard", "bellend", "bitch", "bitchass", "blowjob", "bollocks", "boner",
  "boob", "boobs", "bukkake", "bullshit", "chink", "choad", "chode", "clit",
  "clitoris", "cock", "cocksucker", "cum", "cumshot", "cunnilingus", "cunt",
  "cuntface", "dick", "dickhead", "dickwad", "dildo", "dipshit", "douche",
  "douchebag", "dumbass", "dyke", "erection", "fag", "faggot", "fellatio",
  "fuck", "fucked", "fucker", "fuckface", "fucking", "fuckoff", "fuk",
  "gloryhole", "gtfo", "handjob", "hentai", "hitler", "hoe", "hoes",
  "incest", "jackass", "jizz", "kike", "kkk", "kys", "masturbate", "milf",
  "molest", "motherfucker", "nazi", "nigga", "nigger", "orgasm", "pedo",
  "pedophile", "penis", "phuck", "piss", "pissed", "porn", "porno", "prick",
  "pussy", "queef", "rape", "rapist", "retard", "retarded", "rimjob",
  "scrotum", "sex", "shit", "shithead", "shithole", "skank", "slut", "spic",
  "spunk", "stfu", "swastika", "testicle", "thot", "tit", "tits", "titties",
  "tosser", "tranny", "twat", "vagina", "wank", "wanker", "wetback", "whore",
]);

const PROFANE_COMPACT_STEMS = [
  "asshole", "asswipe", "bastard", "bellend", "bitch", "blowjob", "bollocks",
  "bukkake", "bullshit", "chink", "clitoris", "cocksuck", "cumshot", "cunt",
  "dickhead", "dickwad", "dildo", "dipshit", "douche", "dumbass", "faggot",
  "fuck", "fuk", "gloryhole", "gtfo", "handjob", "hentai", "hitler",
  "jackass", "jizz", "kike", "masturbate", "milf", "molest", "motherfuck",
  "nazi", "nigga", "nigger", "pedophile", "penis", "phuck", "porn",
  "prick", "pussy", "queef", "rapist", "retard", "rimjob", "scrotum",
  "shit", "skank", "slut", "stfu", "swastika", "tranny", "twat",
  "vagina", "wank", "wetback", "whore",
];

const SUFFIXES = new Set(["s", "es", "ed", "er", "ers", "ing", "y", "ty"]);

const LEET_MAP = {
  "0": "o", "1": "i", "!": "i", "3": "e", "4": "a", "@": "a", "5": "s", "$": "s", "7": "t", "8": "b",
};

function normLeet(str) {
  let out = "";
  for (const ch of String(str || "").toLowerCase()) {
    out += LEET_MAP[ch] || ch;
  }
  return out;
}

function collapseRuns(str, maxRun) {
  let out = "";
  let prev = "";
  let run = 0;
  for (const ch of str) {
    if (ch === prev) {
      run++;
      if (run <= maxRun) out += ch;
    } else {
      prev = ch;
      run = 1;
      out += ch;
    }
  }
  return out;
}

function wordMatchesProfanity(word) {
  if (!word || word.length < 2) return false;
  const c1 = collapseRuns(word, 1);
  const c2 = collapseRuns(word, 2);
  if (PROFANE_WORDS.has(word) || PROFANE_WORDS.has(c1) || PROFANE_WORDS.has(c2)) return true;
  for (const bad of PROFANE_WORDS) {
    if (bad.length < 4) continue;
    for (const cand of [word, c2]) {
      if (cand.startsWith(bad) && cand.length <= bad.length + 3) {
        if (SUFFIXES.has(cand.slice(bad.length))) return true;
      }
    }
  }
  return false;
}

export function containsProfanity(raw) {
  if (!raw) return false;
  const tokens = String(raw).match(/[A-Za-z0-9@$!]+/g) || [];
  let singleRun = "";
  let compact = "";

  for (const rawTok of tokens) {
    const tok = normLeet(rawTok);
    compact += tok;
    if (wordMatchesProfanity(tok)) return true;

    const alphaOnly = tok.replace(/[^a-z]/g, "");
    if (alphaOnly.length > 0 && alphaOnly.length < tok.length && wordMatchesProfanity(alphaOnly)) {
      return true;
    }

    if (tok.length === 1) {
      singleRun += tok;
    } else {
      if (singleRun.length >= 3 && wordMatchesProfanity(singleRun)) return true;
      singleRun = "";
    }
  }
  if (singleRun.length >= 3 && wordMatchesProfanity(singleRun)) return true;

  const c1 = collapseRuns(compact, 1);
  const c2 = collapseRuns(compact, 2);
  for (const stem of PROFANE_COMPACT_STEMS) {
    if (compact.includes(stem) || c1.includes(stem) || c2.includes(stem)) return true;
  }
  return false;
}

export function validateCraftDesignation(raw) {
  const clean = String(raw || "").trim();
  if (clean.length < 2) {
    return { ok: false, clean, error: "Enter a satellite name (2–28 characters) visible to other players in the universe." };
  }
  if (clean.length > 28) {
    return { ok: false, clean, error: "Satellite name must be 28 characters or fewer." };
  }
  if (!/^[A-Za-z0-9 _.\-/]+$/.test(clean)) {
    return { ok: false, clean, error: "Use only letters, numbers, spaces, or - _ . / in satellite names." };
  }
  if (!/[A-Za-z0-9]/.test(clean)) {
    return { ok: false, clean, error: "Satellite name must include a letter or number." };
  }
  if (containsProfanity(clean)) {
    return { ok: false, clean, error: "Satellite name blocked by profanity filter — names are visible to other players in the universe." };
  }
  return { ok: true, clean, error: "" };
}

const CALLSIGN_SUGGESTIONS = [
  "AURORA-1", "VANGUARD-1", "SOLARIS-1", "HELIOS-1", "KESTREL-1",
  "MERIDIAN-1", "ZEPHYR-1", "HALCYON-1", "POLARIS-1", "ZENITH-1",
  "ASTRAL-1", "ORION-1", "LYRA-1", "VEGA-1", "ALTAIR-1",
];

export function suggestCleanCallsign(prev = "") {
  const pool = CALLSIGN_SUGGESTIONS.filter(s => s !== prev);
  return pool[Math.floor(Math.random() * pool.length)] || "AURORA-1";
}
