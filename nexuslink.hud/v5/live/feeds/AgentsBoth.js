.pragma library

// AgentsBoth.js - turn the two board samples from feeds/agentsboth.sh into the
// one object the deck reads. Pure: no timers, no files, no Quickshell, so
// verify/tst_agents.qml can drive it with a fixture string.
//
// Input, one JSON object per refresh (the script's whole output):
//   {fetchedAt, blockedWindowDays, byHost:{linux:{ok,reason,fetchedAt,running,
//    ready,blocked,waiting,lastEventTs}, mac:{...same...}}}
//
// Out per host:
//   state   "fresh"  the host answered and its newest board event is at most
//                    staleAfterS old
//           "stale"  the host answered but the board has gone quiet
//           "error"  the host did not answer (ok false); counts are its last
//                    good sample, ageS is how long ago that sample was taken
//   ageS    seconds behind the state, -1 when there is nothing to age
//
// The sums are host sums, and a failed host's last good counts still add in:
// losing ssh for 30 s must not make the Mac's running work disappear.

var HOSTS = ["linux", "mac"]

function num(v) {
    var n = Number(v)
    return (isFinite(n) && n > 0) ? Math.floor(n) : 0
}

function hostState(h, nowS, staleAfterS) {
    if (!h || h.ok !== true)
        return "error"
    var le = Number(h.lastEventTs)
    if (!isFinite(le) || le <= 0)
        return "stale"                       // no events: cannot call it fresh
    return (nowS - le) <= staleAfterS ? "fresh" : "stale"
}

function hostAge(h, state, nowS) {
    var t
    if (state === "error")
        t = Number(h && h.fetchedAt)          // when the last good sample landed
    else
        t = Number(h && h.lastEventTs)        // when the board last moved
    return (isFinite(t) && t > 0) ? Math.max(0, nowS - t) : -1
}

function worst(a, b) {
    var rank = { "fresh": 0, "stale": 1, "error": 2 }
    return (rank[b] || 0) > (rank[a] || 0) ? b : a
}

function errorState(reason, nowS) {
    return {
        "status": "error", "reason": reason,
        "running": 0, "ready": 0, "blocked": 0, "waiting": 0,
        "byHost": {}, "hosts": [],
        "blockedWindowDays": 0, "ageS": -1, "lastEventTs": 0,
        "fetchedAt": 0, "checkedTs": nowS
    }
}

// inflate(raw, nowS, staleAfterS) -> the agents object (never throws)
function inflate(raw, nowS, staleAfterS) {
    if (!(nowS > 0))
        nowS = Math.floor(Date.now() / 1000)
    var o = null
    try {
        o = JSON.parse(String(raw))
    } catch (e) {
        return errorState("unreadable feed output", nowS)
    }
    if (!o || typeof o !== "object" || !o.byHost || typeof o.byHost !== "object")
        return errorState("no byHost in feed output", nowS)

    var byHost = {}
    var hosts = []
    var sums = { "running": 0, "ready": 0, "blocked": 0, "waiting": 0 }
    var status = "fresh"
    var ageS = -1
    var lastTs = 0
    for (var i = 0; i < HOSTS.length; i++) {
        var key = HOSTS[i]
        var h = o.byHost[key]
        if (!h || typeof h !== "object")
            return errorState("feed output has no " + key + " host", nowS)
        var st = hostState(h, nowS, staleAfterS)
        var age = hostAge(h, st, nowS)
        byHost[key] = {
            "state": st,
            "ok": h.ok === true,
            "reason": String(h.reason === undefined ? "" : h.reason),
            "running": num(h.running), "ready": num(h.ready),
            "blocked": num(h.blocked), "waiting": num(h.waiting),
            "ageS": age,
            "fetchedAt": num(h.fetchedAt),
            "lastEventTs": num(h.lastEventTs)
        }
        hosts.push(key)
        sums.running += byHost[key].running
        sums.ready += byHost[key].ready
        sums.blocked += byHost[key].blocked
        sums.waiting += byHost[key].waiting
        status = worst(status, st)
        if (age > ageS)
            ageS = age
        if (byHost[key].lastEventTs > lastTs)
            lastTs = byHost[key].lastEventTs    // the newest board event of the two
    }

    return {
        "status": status, "reason": "",
        "running": sums.running, "ready": sums.ready,
        "blocked": sums.blocked, "waiting": sums.waiting,
        "byHost": byHost, "hosts": hosts,
        "blockedWindowDays": num(o.blockedWindowDays),
        "ageS": ageS, "lastEventTs": lastTs,
        "fetchedAt": num(o.fetchedAt), "checkedTs": nowS
    }
}
