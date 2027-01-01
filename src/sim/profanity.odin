package sim

import "core:strings"

// Public spacecraft callsign & profanity validation.
// Satellite names can be broadcast to other players in the Shared Persistent Sky,
// so designations are checked both in the UI and authoritatively in Odin/server code.
// Designed to block profanity/slurs (including leetspeak, repeated chars, and spaced letters)
// without false-positiving on real astronomy terms (Titan, Uranus, Cassini, Spica, Assay, etc.).

@(private="file")
PROFANE_WORDS := [?]string{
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
}

// Unambiguous stems checked against compact (separator-stripped) text to catch
// obfuscation like "f.u.c.k", "s-h-i-t", "b1tch-sat", without catching astronomy words
// (Titan, Uranus, Janus, Cassini, Spica, Assay, Analyzer, Sextant, Torpedo, Cockpit).
@(private="file")
PROFANE_COMPACT_STEMS := [?]string{
	"asshole", "asswipe", "bastard", "bellend", "bitch", "blowjob", "bollocks",
	"bukkake", "bullshit", "chink", "clitoris", "cocksuck", "cumshot", "cunt",
	"dickhead", "dickwad", "dildo", "dipshit", "douche", "dumbass", "faggot",
	"fuck", "fuk", "gloryhole", "gtfo", "handjob", "hentai", "hitler",
	"jackass", "jizz", "kike", "masturbate", "milf", "molest", "motherfuck",
	"nazi", "nigga", "nigger", "pedophile", "penis", "phuck", "porn",
	"prick", "pussy", "queef", "rapist", "retard", "rimjob", "scrotum",
	"shit", "skank", "slut", "stfu", "swastika", "tranny", "twat",
	"vagina", "wank", "wetback", "whore",
}

@(private="file")
normalize_leet_byte :: proc(c: byte) -> byte {
	ch := c
	if ch >= 'A' && ch <= 'Z' { ch = ch - 'A' + 'a' }
	switch ch {
	case '0': return 'o'
	case '1', '!': return 'i'
	case '3': return 'e'
	case '4', '@': return 'a'
	case '5', '$': return 's'
	case '7': return 't'
	case '8': return 'b'
	}
	return ch
}

@(private="file")
is_ascii_alnum :: proc(c: byte) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
}

@(private="file")
is_leet_char :: proc(c: byte) -> bool {
	return is_ascii_alnum(c) || c == '@' || c == '$' || c == '!'
}

@(private="file")
collapse_runs :: proc(s: string, max_run: int, buf: []byte) -> string {
	n := 0
	run := 0
	prev: byte = 0
	for i := 0; i < len(s) && n < len(buf); i += 1 {
		c := s[i]
		if c == prev {
			run += 1
			if run <= max_run {
				buf[n] = c
				n += 1
			}
		} else {
			prev = c
			run = 1
			buf[n] = c
			n += 1
		}
	}
	return string(buf[:n])
}

@(private="file")
word_matches_profanity :: proc(word: string) -> bool {
	if len(word) < 2 { return false }
	buf1: [64]byte
	buf2: [64]byte
	c1 := collapse_runs(word, 1, buf1[:])
	c2 := collapse_runs(word, 2, buf2[:])
	for bad in PROFANE_WORDS {
		if word == bad || c1 == bad || c2 == bad { return true }
		// Catch simple plural/verb inflections on 4+ letter profane words (e.g. "bitches", "fucks", "shitty")
		if len(bad) >= 4 {
			if strings.has_prefix(word, bad) && len(word) <= len(bad) + 3 {
				suf := word[len(bad):]
				if suf == "s" || suf == "es" || suf == "ed" || suf == "er" || suf == "ers" || suf == "ing" || suf == "y" || suf == "ty" {
					return true
				}
			}
			if strings.has_prefix(c2, bad) && len(c2) <= len(bad) + 3 {
				suf := c2[len(bad):]
				if suf == "s" || suf == "es" || suf == "ed" || suf == "er" || suf == "ers" || suf == "ing" || suf == "y" || suf == "ty" {
					return true
				}
			}
		}
	}
	return false
}

contains_profanity :: proc(raw: string) -> bool {
	if len(raw) == 0 { return false }

	// Pass 1: Tokenize on separators and check normalized words + collapsed single-letter runs ("c o c k", "a.s.s").
	tok_buf: [64]byte
	single_run: [64]byte
	single_n := 0
	compact_buf: [128]byte
	compact_n := 0

	i := 0
	for i < len(raw) {
		for i < len(raw) && !is_leet_char(raw[i]) { i += 1 }
		if i >= len(raw) { break }
		tok_n := 0
		for i < len(raw) && is_leet_char(raw[i]) {
			nc := normalize_leet_byte(raw[i])
			if tok_n < len(tok_buf) {
				tok_buf[tok_n] = nc
				tok_n += 1
			}
			if compact_n < len(compact_buf) {
				compact_buf[compact_n] = nc
				compact_n += 1
			}
			i += 1
		}
		tok := string(tok_buf[:tok_n])
		if word_matches_profanity(tok) { return true }

		// Also check alphabetic-only strip of token (e.g. "fuck1" or "123shit" -> "fuck", "shit")
		alpha_buf: [64]byte
		alpha_n := 0
		for k := 0; k < tok_n; k += 1 {
			if tok_buf[k] >= 'a' && tok_buf[k] <= 'z' {
				alpha_buf[alpha_n] = tok_buf[k]
				alpha_n += 1
			}
		}
		if alpha_n > 0 && alpha_n < tok_n {
			if word_matches_profanity(string(alpha_buf[:alpha_n])) { return true }
		}

		// Accumulate single-character tokens to catch spaced-out profanity ("f u c k", "a s s", "c.o.c.k")
		if tok_n == 1 {
			if single_n < len(single_run) {
				single_run[single_n] = tok_buf[0]
				single_n += 1
			}
		} else {
			if single_n >= 3 && word_matches_profanity(string(single_run[:single_n])) { return true }
			single_n = 0
		}
	}
	if single_n >= 3 && word_matches_profanity(string(single_run[:single_n])) { return true }

	// Pass 2: Compact separator-stripped check against unambiguous severe stems.
	compact := string(compact_buf[:compact_n])
	c1_buf: [128]byte
	c2_buf: [128]byte
	c1 := collapse_runs(compact, 1, c1_buf[:])
	c2 := collapse_runs(compact, 2, c2_buf[:])
	for stem in PROFANE_COMPACT_STEMS {
		if strings.contains(compact, stem) || strings.contains(c1, stem) || strings.contains(c2, stem) {
			return true
		}
	}
	return false
}

// Validates a player-chosen spacecraft/satellite designation before launch or Shared Sky broadcast.
validate_craft_designation :: proc(raw: string) -> (clean: string, ok: bool, err: string) {
	trimmed := strings.trim_space(raw)
	if len(trimmed) < 2 {
		return "", false, "Satellite name must be at least 2 characters."
	}
	if len(trimmed) > 28 {
		return "", false, "Satellite name must be 28 characters or fewer."
	}
	has_alnum := false
	for i := 0; i < len(trimmed); i += 1 {
		c := trimmed[i]
		if is_ascii_alnum(c) {
			has_alnum = true
		} else if c != ' ' && c != '-' && c != '_' && c != '.' && c != '/' {
			return "", false, "Use only letters, numbers, spaces, or - _ . / in satellite names."
		}
	}
	if !has_alnum {
		return "", false, "Satellite name must include a letter or number."
	}
	if contains_profanity(trimmed) {
		return "", false, "Satellite name blocked by profanity filter — names are visible to other players in the universe."
	}
	return trimmed, true, ""
}
