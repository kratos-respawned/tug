package android

import (
	"log"
	"strings"

	"tug/gui"
)

func init() {
	gui.AndroidKeyboard = useKeyboard
}

// Android's own layouts for the xkb ones the window host picks for the Mac's input source (KeyboardLayout.swift).
// Android maps keys with them as on a PC keyboard: letters, digits and their shifted signs match the Mac, the
// characters a Mac makes with Option mostly do not.
var androidLayouts = map[string]string{
	"us": "english_us", "us/intl": "english_us_intl", "us/dvorak": "english_us_dvorak", "us/colemak": "english_us_colemak",
	"gb": "english_uk", "ie": "english_uk", "de": "german", "at": "german", "ch": "swiss_german", "ch/fr_mac": "swiss_french",
	"fr": "french", "be": "belgian", "it": "italian", "es": "spanish", "pt": "portuguese", "br": "brazilian",
	"dk": "danish", "no": "norwegian", "se": "swedish", "fi": "finnish", "nl": "english_us", "pl": "polish",
	"cz": "czech", "cz/qwerty": "czech_qwerty", "hu": "hungarian", "tr": "turkish", "ru": "russian", "ru/mac": "russian_mac",
	"ua": "ukrainian", "gr": "greek", "il": "hebrew", "ara": "arabic", "ca": "french_ca", "ca/eng": "english_us",
	"is": "icelandic", "ee": "estonian", "lv": "latvian", "lt": "lithuanian", "sk": "slovak", "si": "slovenian",
	"hr": "croatian", "bg": "bulgarian", "jp": "english_us", "kr": "english_us",
}

func androidLayout(layout, variant string) string {
	if found, ok := androidLayouts[layout+"/"+variant]; ok {
		return found
	}
	if found, ok := androidLayouts[layout]; ok {
		return found
	}
	return "english_us"
}

// useKeyboard runs the helper once per layout change and boot of the instance, after it has booted.
func useKeyboard(name, layout, variant string) {
	wanted := androidLayout(layout, variant)
	state.Lock()
	found := instances[name]
	if found == nil || found.keyboard == wanted {
		state.Unlock()
		return
	}
	found.keyboard = wanted
	state.Unlock()
	instance, err := load(name)
	if err != nil || !waitFor(instance, "/system/bin/getprop", "sys.boot_completed") {
		return
	}
	command, done, err := execIn(instance, append(helper, "keyboard", wanted), false, helperClasspath)
	if err != nil {
		log.Printf("Android %s keyboard: %v", name, err)
		return
	}
	defer done()
	if output, err := command.CombinedOutput(); err != nil {
		log.Printf("Android %s keyboard %s: %v %s", name, wanted, err, strings.TrimSpace(string(output)))
	}
}
