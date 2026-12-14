class_name LandmarkSpec
extends RefCounted
## Parsed landmark description (TECHNICAL_ARCHITECTURE.md §13.5), as the pipeline writes it
## from tools/osm-pipeline/landmarks.json, e.g. "hall=22;dome=11.7,43;half=4;min=6,64".
## Pure; sizes in metres. Unknown keys are ignored so the format can grow.

## Wall height of the main hall.
var hall: float = 0.0
## Main dome radius and the height of its top (0 = no dome).
var dome_r: float = 0.0
var dome_top: float = 0.0
## Number of half domes around the main dome.
var half_domes: int = 0
## Minaret count and height.
var minarets: int = 0
var minaret_h: float = 0.0


## Parses [param spec]; returns null for an empty or malformed string.
static func parse(spec: String) -> LandmarkSpec:
	if spec.is_empty():
		return null
	var s := LandmarkSpec.new()
	for part in spec.split(";", false):
		var kv: PackedStringArray = part.split("=")
		if kv.size() != 2:
			return null
		var nums: PackedStringArray = kv[1].split(",")
		match kv[0]:
			"hall":
				s.hall = nums[0].to_float()
			"dome":
				if nums.size() != 2:
					return null
				s.dome_r = nums[0].to_float()
				s.dome_top = nums[1].to_float()
			"half":
				s.half_domes = nums[0].to_int()
			"min":
				if nums.size() != 2:
					return null
				s.minarets = nums[0].to_int()
				s.minaret_h = nums[1].to_float()
	return s if s.hall > 0.0 else null


## Highest point of the hall and dome (minarets excluded): the picking and selection height.
func top() -> float:
	return maxf(hall, dome_top)
