package main

import "testing"

func TestSelection(t *testing.T) {
	for _, tc := range []struct {
		names  []string
		target request
		index  int
	}{
		{[]string{"Film.mkv", "sample.mp4", "Extras/ED.mkv"}, request{Episode: 1}, 0},
		{[]string{"S01E03.mkv", "S02E03.mkv"}, request{Season: 2, Episode: 3, Absolute: 15}, 1},
		{[]string{"S01E03.mkv"}, request{Season: 2, Episode: 3}, -1},
		{[]string{"S01E03.mkv", "S01E03.mp4"}, request{Season: 1, Episode: 3}, -1},
		{[]string{"Saison 2/Titre - 01 [1080p].mkv", "Saison 2/Titre - 03v2 [1080p].mkv"}, request{Season: 2, Episode: 3, Absolute: 15, SeasonStart: 1}, 1},
		{[]string{"13.mkv", "15.mkv"}, request{Season: 2, Episode: 3, Absolute: 15, SeasonStart: 1}, 1},
		{[]string{"01.mkv", "03.mkv", "15.mkv"}, request{Season: 2, Episode: 3, Absolute: 15}, 2},
		{[]string{"Fool.Night.S01E12.MULTi.1080p.WEB.H.264.mkv", "Fool.Night.S01E01.MULTi.1080p.WEB.H.264.mkv"}, request{Season: 1, Episode: 1}, 1},
		{[]string{"S01E01-02.mkv"}, request{Season: 1, Episode: 1}, -1},
		{[]string{"Titre.S01E02.DDP5.1.mkv", "Titre.S01E01.DDP5.1.mkv"}, request{Season: 1, Episode: 2}, 0},
		{[]string{"Titre - 02 [5.1] [1080p].mkv", "Titre - 03 [5.1].mkv"}, request{Season: 1, Episode: 2}, 0},
		{[]string{"Titre [S01E02].mkv", "Titre [S01E03].mkv"}, request{Season: 1, Episode: 2}, 0},
		{[]string{"Titre - 02.5.mkv"}, request{Season: 1, Episode: 2}, -1},
	} {
		var videos []video
		for i, name := range tc.names {
			if isVideo(name) {
				videos = append(videos, video{i, name, 100})
			}
		}
		if got := pick(videos, tc.target); got != tc.index {
			t.Errorf("%v: got %d, want %d", tc.names, got, tc.index)
		}
	}
}
