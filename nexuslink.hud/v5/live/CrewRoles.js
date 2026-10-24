.pragma library

// CrewRoles.js
//
// planners: session leads and the chief lanes
// builders: they push commits
// verifiers: QA and review lanes
// utility: everything else (media, sync, links, one-off helpers)

var ORDER = ["planners", "builders", "verifiers", "utility"]

var LABEL = {
    "planners": "PLANNERS",
    "builders": "BUILDERS",
    "verifiers": "VERIFIERS",
    "utility": "UTILITY"
}

var MAP = {
    "default": "planners",
    "chief": "planners",
    "chief-a0": "planners",
    "chief-v3": "planners",
    "roger": "planners",
    "kagaya": "planners",
    "atlas": "planners",

    "minato": "builders",
    "shizune": "builders",
    "yamato": "builders",
    "levi": "builders",

    "neji": "verifiers",
    "urokodaki": "verifiers",
    "ban": "verifiers",
    "kakuzu": "verifiers",
    "itachi": "verifiers",
    "jiraiya": "verifiers",
    "merlin": "verifiers",

    "gowther": "utility",
    "shino": "utility",
    "meliodas": "utility",
    "tanjiro": "utility",
    "yuri": "utility",
    "zenitsu": "utility",
    "shikamaru": "utility",
    "shinobu": "utility",
    "tenten": "utility",
    "hermes-slack": "utility",
    "ibiki": "utility",
    "kakashi": "utility"
}

function roleOf(name) {
    var k = String(name || "").toLowerCase()
    // hasOwnProperty, not a bare lookup: "constructor", "toString" and the rest
    // of Object.prototype are not roles and must fall back to utility
    if (!Object.prototype.hasOwnProperty.call(MAP, k))
        return "utility"
    var r = MAP[k]
    return (typeof r === "string" && r !== "") ? r : "utility"
}
