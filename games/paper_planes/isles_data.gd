extends RefCounted
## WIND ISLES words and unlocks: the islanders' folded-paper notes (a gentle story read in the order they're found,
## across every visit), the stamp book, and the paper colours / patterns your plane unlocks. Our own story: Tilly on
## the windmill island and her friend Bo on the far side, who send letters on the wind because there are no bridges.

## The notes, in story order (the family's Nth note ever found reads line N; after the last, KEEPSAKES).
const NOTES := [
	["TILLY", "Hello, whoever finds this! I'm Tilly. We have no bridges here, so we send letters on the wind."],
	["TILLY", "Grandpa Oak says the wind knows every island by name. He says good morning to it every day."],
	["TILLY", "My best friend Bo lives far across the water. At night I can see his lamp. I wave. He waves back."],
	["TILLY", "The wind took my red scarf today! Bo found it on his roof and folded it into a bird to fly it home."],
	["TILLY", "When the warm air climbs up the cliffs, the bell tower hums. That means it's a good day for flying."],
	["TILLY", "Mum says the first islanders came on a paper boat as big as a house. I'm not sure I believe her."],
	["TILLY", "Bo and I are folding a kite big enough to carry a letter to every island at once."],
	["TILLY", "Our kite flew! Then it got stuck on the lighthouse. The keeper laughed and kept it as a flag."],
	["TILLY", "At sunset the sea turns peach and pink. Grandpa Oak says that's the sky saying goodnight."],
	["TILLY", "I wrote a thank-you letter to the wind and let it go from the Kite Tower. I hope it can read."],
	["TILLY", "If you're reading this, you must be a very good glider. Please say hello to Bo for me!"],
	["BO", "Bo here! Tilly told me a new flyer was visiting. Welcome to the Wind Isles. Come back any time!"],
]
const KEEPSAKES := [
	"A tiny drawing of a whale, folded twice.",
	"A pressed daisy and the word: HELLO.",
	"A map of the clouds, with one marked HOME.",
	"A paper star. On the back: you found me!",
	"A list: tea, string, more paper, kite glue.",
	"A sketch of a puffin wearing a hat.",
]

## Paper colours [id, name, colour, finds needed]. A find = a stamp (a new landmark landed on) or a note.
const COLORS := [
	["cream", "CREAM", Color(1.0, 0.97, 0.88), 0],
	["sky", "SKY BLUE", Color(0.66, 0.84, 1.0), 1],
	["rose", "ROSE", Color(1.0, 0.72, 0.78), 3],
	["mint", "MINT", Color(0.68, 0.95, 0.8), 5],
	["lilac", "LILAC", Color(0.8, 0.72, 1.0), 8],
	["sun", "SUNFLOWER", Color(1.0, 0.88, 0.45), 11],
	["peach", "PEACH", Color(1.0, 0.76, 0.6), 15],
	["dusk", "DUSK", Color(0.55, 0.6, 0.9), 20],
]
## Patterns [id, name, finds needed] (isles.gd's paper shader draws them).
const PATTERNS := [
	["plain", "PLAIN", 0],
	["stripes", "STRIPES", 2],
	["dots", "DOTS", 4],
	["waves", "WAVES", 7],
	["stars", "STARS", 10],
	["checks", "CHECKS", 13],
]
const INK := Color(0.32, 0.36, 0.55)  ## the pattern's ink


static func save_defaults() -> Dictionary:
	return {"isles_kept": 0, "isles_notes": 0, "isles_book": {}, "isles_found": {}, "isles_looks": {}, "isles_tried": false}


## The family has been to the WIND ISLES (the mode pick's NEW! tag goes away; core/new_badge.gd). Saves from before
## the flag count a find or a note as a visit.
static func tried(data: Dictionary) -> bool:
	return bool(data.get("isles_tried", false)) or int(data.get("isles_notes", 0)) > 0 or finds(data) > 0


## How many finds (stamps + notes) unlock what: ids of colours / patterns unlocked at `finds`.
static func unlocked(list: Array, finds: int) -> Array:
	var out: Array = []
	for e in list:
		if finds >= int(e[e.size() - 1]):
			out.append(String(e[0]))
	return out


## The names unlocked between two counts (for the "NEW PAPER!" toast).
static func newly(before: int, after: int) -> Array:
	var out: Array = []
	for e in COLORS:
		if before < int(e[3]) and after >= int(e[3]):
			out.append(String(e[1]))
	for e in PATTERNS:
		if before < int(e[2]) and after >= int(e[2]):
			out.append(String(e[1]))
	return out


static func color_of(id: String) -> Color:
	for e in COLORS:
		if String(e[0]) == id:
			return e[2]
	return COLORS[0][2]


static func pattern_index(id: String) -> int:
	for i in PATTERNS.size():
		if String(PATTERNS[i][0]) == id:
			return i
	return 0


## The next unlocked id after `cur` in `list` (wraps).
static func cycle(list: Array, cur: String, finds: int) -> String:
	var un := unlocked(list, finds)
	if un.is_empty():
		return String(list[0][0])
	var i := un.find(cur)
	return String(un[(i + 1) % un.size()])


## The note the family's `n`th find reads: [who, line].
static func note_line(n: int) -> Array:
	if n < NOTES.size():
		return NOTES[n]
	return ["KEEPSAKE", KEEPSAKES[(n - NOTES.size()) % KEEPSAKES.size()]]


## Finds so far from a save.
static func finds(data: Dictionary) -> int:
	var n := int(data.get("isles_notes", 0))
	var book: Variant = data.get("isles_book", {})
	if book is Dictionary:
		for k in book:
			n += int(book[k])
	return n
