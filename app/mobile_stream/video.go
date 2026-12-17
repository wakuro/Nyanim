package main

import (
	"path"
	"regexp"
	"strconv"
	"strings"
)

type request struct {
	Magnet                                 string
	Season, Episode, Absolute, SeasonStart int
	FileIndex                              *int
	Position                               float64
}

type video struct {
	Index  int    `json:"index"`
	Name   string `json:"name"`
	Length int64  `json:"length"`
}

var formats = map[string]string{
	".mkv": "video/x-matroska", ".mp4": "video/mp4", ".m4v": "video/mp4", ".mov": "video/quicktime",
	".webm": "video/webm", ".avi": "video/x-msvideo", ".ts": "video/mp2t",
}

var (
	extra        = regexp.MustCompile(`(?i)\b(samples?|bonus|extras?|trailers?|teasers?|previews?|creditless|openings?|endings?|(?:nc)?(?:op|ed)s?|pv|cm)\d*(?:v\d+)?\b`)
	season       = regexp.MustCompile(`(?i)\bs(?:eason|aison)?[ .-]*(\d{1,3})(?:\b|e\d)`)
	episode      = regexp.MustCompile(`(?i)\b(?:(?:s(\d{1,3})[ .-]*)?e(?:p(?:isode)?)?[ .-]*|(\d{1,2})x)(\d{1,5})(?:v\d+)?\b`)
	multi        = regexp.MustCompile(`(?i)\d(?:e|\s*[-+&~]\s*e?)\d{1,5}(?:v\d+)?\b`)
	plain        = regexp.MustCompile(`(?i)(?:^|[ .-])(\d{1,4})(?:v\d+)?(?:$|[ .]+(?:\d{3,4}p|vostfr|multi|repack|web|bluray|bd|vf)\b)`)
	tags         = regexp.MustCompile(`(?i)\[[^\]]*\]|\([^)]*\)|\b[hx]\.?26[45]\b`)
	bracket      = regexp.MustCompile(`(?i)\[((?:s\d{1,3}e|ep?)?\d{1,4}(?:v\d+)?)\]`)
	seasonPrefix = regexp.MustCompile(`(?i)\bs\d{1,3}e`)
	fraction     = regexp.MustCompile(`(?i)\b(?:ep?|\d{1,3}x)?\d+\.\d+\b`)
)

func isVideo(name string) bool {
	return formats[strings.ToLower(path.Ext(name))] != "" && !extra.MatchString(strings.ReplaceAll(name, "_", " "))
}

func number(s string) int { n, _ := strconv.Atoi(s); return n }

// On ne choisit jamais l'épisode par sa position dans le répertoire. Un lot
// peut contenir plusieurs saisons, des bonus ou deux encodages du même épisode.
func pick(files []video, q request) int {
	var matches []int
	unmarked := map[int]int{}
	first := 100000
	for _, file := range files {
		if q.FileIndex != nil {
			if file.Index == *q.FileIndex {
				return file.Index
			}
			continue
		}
		name := strings.ReplaceAll(file.Name, "_", " ")
		stem := strings.TrimSuffix(path.Base(name), path.Ext(name))
		wrong := false
		marked := false
		for _, part := range strings.Split(name, "/") {
			markers := season.FindAllStringSubmatch(part, -1)
			if len(markers) == 1 {
				marked = true
				wrong = wrong || q.Season > 0 && number(markers[0][1]) != q.Season
			}
		}
		if wrong {
			continue
		}
		if q.Episode == 0 && q.Absolute == 0 {
			if len(files) == 1 {
				return file.Index
			}
			continue
		}
		clean := strings.TrimSpace(tags.ReplaceAllString(bracket.ReplaceAllString(stem, " $1 "), " "))
		if multi.MatchString(seasonPrefix.ReplaceAllString(clean, " ")) || fraction.MatchString(clean) {
			continue
		}
		markers := episode.FindAllStringSubmatch(clean, -1)
		if len(markers) > 1 {
			continue
		}
		n := 0
		local := false
		if len(markers) == 1 {
			m := markers[0]
			s := number(m[1] + m[2])
			local = s > 0
			if local && q.Season > 0 && q.Season != s {
				continue
			}
			n = number(m[3])
		} else if m := plain.FindStringSubmatch(clean); m != nil {
			n = number(m[1])
			if n == 480 || n == 720 || n == 1080 || n == 2160 || (n >= 1900 && n <= 2099) {
				n = 0
			}
		}
		switch {
		case n == 0:
			if len(files) == 1 && len(markers) == 0 {
				matches = append(matches, file.Index)
			}
		case local:
			if n == q.Episode {
				matches = append(matches, file.Index)
			}
		case q.SeasonStart > 0 && q.Absolute > q.Episode && len(files) > 1:
			unmarked[file.Index] = n
			first = min(first, n)
		case !marked && q.Absolute > 0 && len(files) > 1:
			if n == q.Absolute {
				matches = append(matches, file.Index)
			}
		case n == q.Episode || n == q.Absolute:
			matches = append(matches, file.Index)
		}
	}
	for i, n := range unmarked {
		if first == q.SeasonStart && n == q.Episode || first == q.SeasonStart+q.Absolute-q.Episode && n == q.Absolute {
			matches = append(matches, i)
		}
	}
	if len(matches) == 1 {
		return matches[0]
	}
	return -1
}
