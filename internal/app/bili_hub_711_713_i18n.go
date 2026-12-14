package app

func init() {
	for zh, en := range map[string]string{
		"最多弹幕": "Most danmaku",
	} {
		if _, exists := enText[zh]; !exists {
			enText[zh] = en
		}
	}
}
