// Account rules for Flying With Sharp Objects. Runs inside Nakama (its built-in JavaScript, ES5).
// Rules this file enforces (DESIGN.md "Accounts"):
//   - The only way in is a random ID the game made up. No email, Google, Facebook, ...
//   - The player's name is the only text a phone can store, and it goes through the filter below. No chat, no open storage.
//   - Phones only reach the RPCs registered at the bottom. Every other call is refused.
// Never log device IDs, recovery codes or addresses.

var SETUP = "setup";        // {look, arena, weapon, ability}, owned by the player, phones can't touch it directly
var RECOVERY = "recovery";  // owner's record: {hash}; lookup record (no owner), key = hash: {user}
var NOBODY = "00000000-0000-0000-0000-000000000000";
var ALPHABET = "ABCDEFGHJKMNPQRSTVWXYZ23456789"; // 30 letters and digits, none easily confused
var CODE_LEN = 16;          // about 78 bits: can't be guessed
var TRIES = 5;              // wrong codes per account before a wait
var TRIES_ADDRESS = 20;     // and per internet address (kept in memory only, never stored)
var WAIT_SEC = 900;

var MATCH = "match";          // one per match, no owner, key = match id: what happened
var RECORDING = "recording";  // no owner, key = match id: the inputs, to replay it
var HISTORY = "history";      // one per player per match, newest first: their side of it
var TOTALS = "totals";        // one per player: wins, losses, draws, per weapon
var MAIL = "mail";            // from us to one player, newest first: {kind, about?, name?, sent, read: 0 or when}
var MAIL_DAYS = 90;           // read mail goes after this; unread mail stays
var MAIL_MOST = 50;           // shown in the inbox
var KEEP_DAYS = { match: 90, history: 90, recording: 30 };
var TICKET_SEC = 60;

// Players type their name. If we remove one, they get "First Second 1234" from these words until they type
// another, so every pair must be harmless.
var FIRST = "Bold Bouncy Brave Breezy Bright Calm Cheery Clever Cosmic Daring Dizzy Eager Epic Fancy Fearless Fierce Frosty Gentle Giddy Golden Happy Jolly Keen Kind Lively Loyal Lucky Merry Mighty Nimble Noble Peppy Plucky Polite Quick Quiet Royal Rusty Silly Sleepy Snowy Speedy Stormy Sturdy Sunny Swift Witty Zippy".split(" ");
var SECOND = "Arrow Badger Banner Bard Bear Castle Comet Dragon Eagle Falcon Feather Finch Fox Gander Goose Griffin Hawk Heron Jester Kestrel Kite Lantern Lion Llama Lynx Meteor Moose Otter Owl Panda Parrot Pegasus Phoenix Pigeon Puffin Quill Raven Robin Rocket Shield Sparrow Stork Swan Tiger Toucan Turtle Wolf Wyvern".split(" ");
var BAD_NUMBERS = /69|666|88|420|911|1312|8008/;

var REMOVED = "removed_name"; // no owner, key = nameKey: names we took away, which nobody may take again
var FINE = "fine_name";       // no owner, key = nameKey: names we looked at and allowed; reports about them are ignored
var REPORT = "report";        // owned by the reported player, key = nameKey: {name, by: [reporters, hashed], first, hidden}
var RECORD = "record";        // one per player who was in trouble: {removed, warned, suspended}. Mail can be deleted; this can't
var BAN = "ban";              // {online, about, name}: until when they can't play online / choose their own name; 0 = they can
var FOREVER = 9999999999;
var HIDE_AT = 3;              // reports from this many players hide the name until we've looked at it
var REPORTS_MOST = 20;        // per account before a wait
var NAME_MIN = 3, NAME_MAX = 14;  // the same in client/profile.gd
var NAME_TRIES = 30;              // per account before a wait, so nobody can test the filter all day

// Words no name may contain. ROT13, only so the file isn't unpleasant to read. This stops the obvious;
// the rest needs reports and a person (DESIGN.md "Typed names").
//   ANYWHERE: refused even across spaces.  INSIDE: in any word of the name.
//   WHOLE: only as a whole word, because they hide in harmless ones ("Bass", "Hancock", "Torpedo").
var ANYWHERE = rot13("shpx avttre avttn snttbg phag uvgyre");
var INSIDE = rot13("shx spx fuvg ovgpu jubre fyhg chffl cravf intvan anmv xvxr puvax tbbx ergneq genaal jrgonpx ornare xxx cbea obbo wvmm qvyqb uragnv crqbcuvyr zbyrfg nffubyr onfgneq jnaxre qvpxurnq fhvpvqr ubybpnhfg zvys");
var WHOLE = rot13("snt qvpx pbpx encr encvfg fcvp pbba cnxv frk frkl nany nahf phz gvg crqb nff gjng jnax qlxr xlf urvy ubeal ahqr arteb avt phpx");
var LOOKALIKE = { a: "a4", b: "b8", e: "e3", g: "g9", i: "i1l", l: "l1", o: "o0", s: "s5z", t: "t7", u: "uv" };
// Names that would pass for us or for a word the game itself shows in place of a name.
var OURS = ["admin", "administrator", "mod", "moderator", "official", "staff", "support", "developer", "system", "bot", "you", "opponent",
    "dummy", "player", "player1", "player2", "deletedplayer", "unnamedplayer", "flyingwithsharpobjects", "fwso"];

var UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
var INVALID = 3, NOT_FOUND = 5, TAKEN = 6, DENIED = 7, TOO_MANY = 8, UNAVAILABLE = 14;

function fail(message, code) {
    throw { message: message, code: code };
}

function refuse(ctx, logger, nk, req) {
    fail("not available", DENIED);
}

function refuseRt(ctx, logger, nk, envelope) {
    fail("not available", DENIED);
}

// A phone could send a typed username or extra values along with its ID: drop them.
function beforeDevice(ctx, logger, nk, req) {
    var id = req.account && req.account.id;
    if (typeof id !== "string" || !/^[0-9a-f]{64}$/.test(id)) {
        fail("bad id", INVALID);
    }
    req.username = "";
    req.account.vars = {};
    return req;
}

function parse(payload, max) {
    var d = null;
    if (typeof payload === "string" && payload.length <= (max || 4096)) {
        try { d = JSON.parse(payload); } catch (e) { d = null; }
    }
    if (d === null || typeof d !== "object" || Array.isArray(d)) {
        fail("bad request", INVALID);
    }
    return d;
}

function needUser(ctx) {
    if (!ctx.userId) {
        fail("sign in first", DENIED);
    }
    return ctx.userId;
}

// Item choices are catalog ids: short, lower case, no spaces. Nothing else gets stored.
function choices(d) {
    var out = {};
    if (d === null || typeof d !== "object" || Array.isArray(d)) {
        fail("bad setup", INVALID);
    }
    var keys = Object.keys(d);
    if (keys.length > 32) {
        fail("bad setup", INVALID);
    }
    for (var i = 0; i < keys.length; i++) {
        var v = d[keys[i]];
        if (!/^[a-z_]{1,16}$/.test(keys[i]) || typeof v !== "string" || !/^[a-z0-9_]{1,40}$/.test(v)) {
            fail("bad setup", INVALID);
        }
        out[keys[i]] = v;
    }
    return out;
}

function smallInt(v) {
    if (typeof v !== "number" || v % 1 !== 0 || v < 0 || v > 15) {
        fail("bad setup", INVALID);
    }
    return v;
}

function readOne(nk, collection, key, userId) {
    var r = nk.storageRead([{ collection: collection, key: key, userId: userId }]);
    return r.length > 0 ? r[0].value : null;
}

function priv(collection, key, userId, value) {  // permission 0 = phones can neither read nor write it
    return { collection: collection, key: key, userId: userId, value: value, permissionRead: 0, permissionWrite: 0 };
}

// ---------------------------------------------------------------- names

// A typed name is kept twice: as typed (Nakama's display name) and as "n." + nameKey (its username, which
// the database keeps unique). A name we gave looks like "Brave_Goose_4821". Accounts start with random
// letters as username: no name yet.
function shown(u) {
    if (u.username.slice(0, 2) === "n.") {
        return u.displayName;
    }
    return /^[A-Z][a-z]+_[A-Z][a-z]+_[0-9]{4}$/.test(u.username) ? u.username.replace(/_/g, " ") : "";
}

// Names with the same key count as the same: "Redderick", "red-derick" and "REDDER1CK".
function nameKey(name) {
    return name.toLowerCase().replace(/[ _.\-]/g, "").replace(/0/g, "o").replace(/[1l]/g, "i");
}

function rot13(words) {
    return words.replace(/[a-z]/g, function (c) { return String.fromCharCode((c.charCodeAt(0) - 84) % 26 + 97); }).split(" ");
}

// Finds a word also when letters are repeated or swapped for digits. A double letter must stay double.
function wordPattern(word) {
    return word.replace(/(.)\1*/g, function (run, c) { return "[" + (LOOKALIKE[c] || c) + "]{" + run.length + ",}"; });
}

function nameAllowed(name) {
    if (typeof name !== "string" || name.length < NAME_MIN || name.length > NAME_MAX || !/^[A-Za-z0-9]+([ _.\-][A-Za-z0-9]+)*$/.test(name)) {
        return false;
    }
    if (!/[A-Za-z]/.test(name) || name.replace(/[^0-9]/g, "").length > 6) {  // a phone number, say
        return false;
    }
    var low = name.toLowerCase(), joined = low.replace(/[^a-z0-9]/g, "");
    if (/^(www|https?)\b|[.](com|net|org|gg|io|tv|me|co|uk)$|1488/.test(low) || OURS.map(nameKey).indexOf(nameKey(name)) >= 0) {
        return false;
    }
    var has = function (text) { return function (w) { return new RegExp(wordPattern(w)).test(text); }; };
    if (ANYWHERE.some(has(joined))) {
        return false;
    }
    // "BigFoot 99" is the words big, foot and 99. Single letters in a row are read together ("a s s").
    var words = name.replace(/([a-z])([A-Z])/g, "$1 $2").toLowerCase().split(/[^a-z0-9]+/).concat(low.split(/[^a-z0-9]+/));
    (low.match(/\b[a-z0-9]([ _.\-][a-z0-9])+\b/g) || []).forEach(function (run) { words.push(run.replace(/[^a-z0-9]/g, "")); });
    return !words.some(function (word) {
        var bare = word.replace(/^[0-9]+|[0-9]+$/g, "");
        return INSIDE.some(has(word)) || WHOLE.some(function (w) {
            var whole = new RegExp("^" + wordPattern(w) + "s?$");
            return whole.test(word) || whole.test(bare);
        });
    });
}

// {account id: name}. Accounts that no longer exist are missing.
function namesOf(nk, ids) {
    var out = {};
    if (ids.length > 0) {
        nk.usersGetId(ids).forEach(function (u) { out[u.userId] = shown(u); });
    }
    return out;
}

// The same, as other players see them: "" for a name that's hidden while we check it.
function publicNames(nk, ids) {
    var out = {}, asked = [];
    (ids.length > 0 ? nk.usersGetId(ids) : []).forEach(function (u) {
        out[u.userId] = shown(u);
        if (u.username.slice(0, 2) === "n.") {
            asked.push({ collection: REPORT, key: u.username.slice(2), userId: u.userId });
        }
    });
    (asked.length > 0 ? nk.storageRead(asked) : []).forEach(function (o) {
        if (o.value.hidden) {
            out[o.userId] = "";
        }
    });
    return out;
}

function ownerOf(nk, username) {
    var u = nk.usersGetUsername([username]);
    return u.length > 0 ? u[0].userId : "";
}

// {name} -> {name}. 400 = not allowed, 409 = someone has it, 429 = too many tries.
function rpcNameSet(ctx, logger, nk, payload) {
    var user = needUser(ctx);
    var name = parse(payload).name;
    var tries = nk.localcacheGet("names:" + user, 0);
    if (tries >= NAME_TRIES) {
        fail("too many tries, wait a while", TOO_MANY);
    }
    nk.localcachePut("names:" + user, tries + 1, WAIT_SEC);
    var locked = banOf(nk, user).name;
    if (locked > 0) {
        return JSON.stringify({ locked: true, text: "You can't choose your own name" + until(locked) + "." });
    }
    if (!nameAllowed(name) || readOne(nk, REMOVED, nameKey(name), NOBODY) !== null) {
        fail("name not allowed", INVALID);
    }
    if (namesOf(nk, [user])[user] === undefined) {
        fail("no such account", DENIED);
    }
    var key = "n." + nameKey(name);
    var owner = ownerOf(nk, key);
    if (owner === "" || owner === user) {
        try {
            nk.accountUpdateId(user, key, name, null, null, null, null, null);
            return JSON.stringify({ name: name });
        } catch (e) {  // someone else took it this very moment?
            owner = ownerOf(nk, key);
        }
    }
    fail(owner === "" || owner === user ? "busy, try again" : "name taken", owner === "" || owner === user ? UNAVAILABLE : TAKEN);
}

// {name} -> {name: the one they have now}. Not for phones.
function rpcNameRemove(ctx, logger, nk, payload) {
    needServer(ctx);
    var key = nameKey(String(parse(payload).name));
    var user = ownerOf(nk, "n." + key);
    if (user === "") {
        fail("nobody has that name", NOT_FOUND);
    }
    return JSON.stringify({ name: takeName(nk, user, key, false, 0) });
}

// Takes a typed name away for good: its owner gets one made of our words, a Mail about it, and may type
// another, unless `lock` says until when they can't. All of it happens or none. Returns their new name.
function takeName(nk, user, key, warn, lock) {
    for (var i = 0; i < 60; i++) {
        var b = new Uint8Array(nk.secureRandomBytes(4));
        var number = String(1000 + (b[2] * 256 + b[3]) % 9000);
        if (BAD_NUMBERS.test(number)) {
            continue;
        }
        var given = FIRST[b[0] % FIRST.length] + "_" + SECOND[b[1] % SECOND.length] + "_" + number;
        var name = given.replace(/_/g, " ");
        var writes = [priv(REMOVED, key, NOBODY, {}), mail(nk, user, "name_removed", { name: name, locked: lock }), record(nk, user, { removed: 1, warned: warn ? 1 : 0 })];
        if (lock > 0) {
            var ban = banOf(nk, user);
            ban.name = lock;
            writes.push(priv(BAN, "main", user, ban));
        }
        if (warn) {
            writes.push(mail(nk, user, "warning", { about: "name" }));
        }
        try {
            nk.multiUpdate([{ userId: user, username: given, displayName: "" }], writes, [{ collection: REPORT, key: key, userId: user }]);
            return name;
        } catch (e) {
            // someone has it: try another
        }
    }
    fail("busy, try again", UNAVAILABLE);
}

// The player's record with this added, ready to be written.
function record(nk, user, add) {
    var r = recordOf(nk, user);
    Object.keys(add).forEach(function (k) { r[k] += add[k]; });
    return priv(RECORD, "main", user, r);
}

function recordOf(nk, user) {
    var r = readOne(nk, RECORD, "main", user) || {};
    return { removed: r.removed || 0, warned: r.warned || 0, suspended: r.suspended || 0 };
}

// ---------------------------------------------------------------- suspensions

// What's in force now. One that has run out counts as 0. They can always sign in, read Mail and play bots.
function banOf(nk, user) {
    var b = readOne(nk, BAN, "main", user) || { online: 0, about: "", name: 0 }, now = Date.now() / 1000;
    return { online: b.online > now ? b.online : 0, about: b.about, name: b.name > now ? b.name : 0 };
}

function until(when) {
    var months = "January February March April May June July August September October November December".split(" ");
    var d = new Date(when * 1000);
    return when === FOREVER ? " any more" : " until " + d.getUTCDate() + " " + months[d.getUTCMonth()] + " " + d.getUTCFullYear();
}

function suspendedText(about, when) {
    return "You can't play online" + until(when) + ". The reason is " + WARNINGS[about].what + ".\n\nYou can still play against bots.";
}

// The player called `name`, typed or given by us, or the account itself.
function findPlayer(nk, d) {
    var user = "";
    if (typeof d.account === "string" && UUID.test(d.account)) {
        user = Object.keys(namesOf(nk, [d.account]))[0] || "";
    } else if (typeof d.name === "string") {
        user = ownerOf(nk, "n." + nameKey(d.name)) || ownerOf(nk, d.name.replace(/ /g, "_"));
    }
    if (user === "") {
        fail("nobody has that name", NOT_FOUND);
    }
    return user;
}

// {name or account, days, about: cheating | trading}. days: 1 or more, -1 = for good, 0 = end every
// suspension now, including the one on their name. Not for phones.
function rpcPlayerSuspend(ctx, logger, nk, payload) {
    needServer(ctx);
    var d = parse(payload), days = d.days;
    if (typeof days !== "number" || days % 1 !== 0 || days < -1 || days > 3650) {
        fail("days must be 1 to 3650", INVALID);
    }
    if (days !== 0 && ["cheating", "trading"].indexOf(d.about) < 0) {
        fail("suspend for one of: cheating, trading", INVALID);
    }
    var user = findPlayer(nk, d), ban = banOf(nk, user);
    if (days === 0) {
        if (ban.online === 0 && ban.name === 0) {
            fail("that player isn't suspended", NOT_FOUND);
        }
        nk.storageWrite([priv(BAN, "main", user, { online: 0, about: "", name: 0 }), mail(nk, user, "ended", { online: ban.online > 0, name: ban.name > 0 })]);
        return "{}";
    }
    ban.online = days === -1 ? FOREVER : Math.floor(Date.now() / 1000) + days * 86400;
    ban.about = d.about;
    nk.storageWrite([priv(BAN, "main", user, ban), mail(nk, user, "suspended", { about: d.about, until: ban.online }), record(nk, user, { suspended: 1 })]);
    return "{}";
}

// Everyone who is suspended now. Not for phones.
function rpcSuspensionsGet(ctx, logger, nk, payload) {
    needServer(ctx);
    var rows = nk.sqlQuery("SELECT user_id::text AS account FROM storage WHERE collection = $1 AND greatest((value->>'online')::bigint, (value->>'name')::bigint)"
        + " > extract(epoch FROM now()) ORDER BY update_time DESC LIMIT 200", [BAN]);
    var names = namesOf(nk, rows.map(function (r) { return r.account; }));
    return JSON.stringify({
        players: rows.map(function (r) {
            var b = banOf(nk, r.account);
            return {
                account: r.account, name: names[r.account] || "", online: b.online > 0 ? until(b.online).trim() : "",
                about: b.online > 0 ? WARNINGS[b.about].what : "", named: b.name > 0 ? until(b.name).trim() : ""
            };
        })
    });
}

// ---------------------------------------------------------------- reports

// {match, name: the one the phone showed}. Only someone who played that match can report, and each player
// counts once per name. The answer never says what happened to earlier reports.
function rpcReportName(ctx, logger, nk, payload) {
    var user = needUser(ctx), d = parse(payload);
    if (typeof d.match !== "string" || !/^[0-9a-f]{32}$/.test(d.match) || typeof d.name !== "string") {
        fail("bad request", INVALID);
    }
    var sent = nk.localcacheGet("reports:" + user, 0);
    if (sent >= REPORTS_MOST) {
        fail("too many reports, wait a while", TOO_MANY);
    }
    var match = readOne(nk, MATCH, d.match, NOBODY);
    if (match === null || match.players.indexOf(user) < 0) {  // not saved yet, too old, or not theirs
        fail("no such match", NOT_FOUND);
    }
    nk.localcachePut("reports:" + user, sent + 1, WAIT_SEC);
    var other = match.players[1 - match.players.indexOf(user)], key = nameKey(d.name);
    var them = other === NOBODY ? [] : nk.usersGetId([other]);
    // Deleted, renamed since, or a name we gave or have allowed: nothing to look at.
    if (them.length === 0 || them[0].username !== "n." + key || readOne(nk, FINE, key, NOBODY) !== null) {
        return "{}";
    }
    var who = nk.sha256Hash(other + ":" + user);
    for (var attempt = 0; attempt < 5; attempt++) {
        var old = nk.storageRead([{ collection: REPORT, key: key, userId: other }]);
        var r = old.length > 0 ? old[0].value : { name: them[0].displayName, by: [], first: Math.floor(Date.now() / 1000), hidden: false };
        if (r.by.indexOf(who) >= 0 || r.by.length >= 100) {
            return "{}";
        }
        r.by.push(who);
        var writes = [priv(REPORT, key, other, r)];
        writes[0].version = old.length > 0 ? old[0].version : "*";  // refused if another report came in meanwhile
        if (!r.hidden && r.by.length >= HIDE_AT) {
            r.hidden = true;
            writes.push(mail(nk, other, "name_checking", {}));
        }
        try {
            nk.storageWrite(writes);
            return "{}";
        } catch (e) {
            // try again
        }
    }
    fail("busy, try again", UNAVAILABLE);
}

// What's waiting for us, most reported first. Not for phones.
function rpcReportsGet(ctx, logger, nk, payload) {
    needServer(ctx);
    var rows = nk.sqlQuery("SELECT user_id::text AS account, key, value::text AS value FROM storage WHERE collection = $1"
        + " ORDER BY jsonb_array_length(value->'by') DESC, create_time LIMIT 100", [REPORT]);
    return JSON.stringify({
        reports: rows.map(function (row) {
            var r = JSON.parse(row.value), rec = recordOf(nk, row.account);
            return {
                account: row.account, key: row.key, name: r.name, reports: r.by.length, hidden: r.hidden, first: r.first,
                current: ownerOf(nk, "n." + row.key) === row.account, removed: rec.removed, warned: rec.warned, suspended: rec.suspended
            };
        })
    });
}

// {account, key, what: fine | remove | warn (remove and warn) | lock30 | lock (remove, and no name of
// their own for 30 days or for good)}. Not for phones.
function rpcReportDecide(ctx, logger, nk, payload) {
    needServer(ctx);
    var d = parse(payload), what = d.what, key = String(d.key), user = String(d.account);
    if (["fine", "remove", "warn", "lock30", "lock"].indexOf(what) < 0 || !UUID.test(user)) {
        fail("bad request", INVALID);
    }
    var r = readOne(nk, REPORT, key, user);
    if (r === null) {
        fail("already decided", NOT_FOUND);
    }
    var gone = [{ collection: REPORT, key: key, userId: user }];
    if (what === "fine") {
        nk.multiUpdate([], [priv(FINE, key, NOBODY, {})].concat(r.hidden ? [mail(nk, user, "name_fine", { name: r.name })] : []), gone);
        return "{}";
    }
    if (ownerOf(nk, "n." + key) === user) {
        var lock = what === "lock" ? FOREVER : what === "lock30" ? Math.floor(Date.now() / 1000) + 30 * 86400 : 0;
        return JSON.stringify({ name: takeName(nk, user, key, what === "warn", lock) });
    }
    // They have changed it themselves: only make sure nobody uses it again.
    nk.multiUpdate([], [priv(REMOVED, key, NOBODY, {})].concat(
        what !== "remove" ? [record(nk, user, { warned: 1 }), mail(nk, user, "warning", { about: "name" })] : []), gone);
    return "{}";
}

// ---------------------------------------------------------------- mail

// What we warn players about. The person sending one picks from these, so no message is written by hand.
var WARNINGS = {
    name: { title: "A warning about your name", what: "using a name that breaks our rules", next: "we may stop you from choosing your own name" },
    cheating: { title: "A warning about cheating", what: "cheating in online matches", next: "we may stop you from playing online" },
    trading: { title: "A warning about fixed matches", what: "agreeing with someone else who wins a match", next: "we may stop you from playing online" }
};

// Written here and not in the app, so a text can be changed or added without a new build.
// Never repeat a removed name.
function mailText(m) {
    if (m.kind === "name_removed") {
        return { title: "We changed your name", text: "Your name broke our rules, so we took it away. We gave you the name "
            + m.name + " instead.\n\n" + (m.locked > 0 ? "You can't choose your own name" + until(m.locked) + "."
                : "You can type a new one in Profile. Please pick one that's OK for everyone.") };
    }
    if (m.kind === "name_checking") {
        return { title: "We're checking your name", text: "Some players told us your name isn't OK. Other players can't see it until we've looked at it."
            + "\n\nYou don't have to do anything. We'll write to you when we've decided." };
    }
    if (m.kind === "name_fine") {
        return { title: "Your name is fine", text: "We checked your name, " + m.name + ", and it's OK. Everyone can see it again.\n\nSorry for the trouble." };
    }
    if (m.kind === "suspended") {
        return { title: "You can't play online" + (m.until === FOREVER ? " any more" : " for a while"), text: suspendedText(m.about, m.until) };
    }
    if (m.kind === "ended") {
        return { title: "Your suspension is over", text: "We ended it early. " + (m.online ? "You can play online again." : "")
            + (m.online && m.name ? " " : "") + (m.name ? "You can choose your own name again, in Profile." : "") };
    }
    if (m.kind === "warning" && WARNINGS[m.about]) {
        return { title: WARNINGS[m.about].title, text: "This is a warning for " + WARNINGS[m.about].what + ".\n\nPlease don't do it again. If you do, "
            + WARNINGS[m.about].next + "." };
    }
    return null;
}

// One message, ready to be written.
function mail(nk, user, kind, more) {
    var now = Math.floor(Date.now() / 1000);
    more.kind = kind;
    more.sent = now;
    more.read = 0;
    return priv(MAIL, ("0000000000" + (9999999999 - now)).slice(-10) + "-" + hex(nk.secureRandomBytes(4)), user, more);
}

function rpcMailGet(ctx, logger, nk, payload) {
    var user = needUser(ctx), out = [];
    (nk.storageList(user, MAIL, MAIL_MOST).objects || []).forEach(function (o) {
        var t = mailText(o.value);
        if (t !== null) {
            out.push({ id: o.key, title: t.title, text: t.text, sent: o.value.sent, read: o.value.read > 0 });
        }
    });
    return JSON.stringify({ mail: out });
}

function mailId(payload) {
    var id = parse(payload).id;
    if (typeof id !== "string" || !/^[0-9]{10}-[0-9a-f]{8}$/.test(id)) {
        fail("bad request", INVALID);
    }
    return id;
}

// {id}: the player deleted it.
function rpcMailDelete(ctx, logger, nk, payload) {
    var user = needUser(ctx);
    nk.storageDelete([{ collection: MAIL, key: mailId(payload), userId: user }]);
    return "{}";
}

// {id}: the player opened it.
function rpcMailRead(ctx, logger, nk, payload) {
    var user = needUser(ctx), id = mailId(payload);
    var m = readOne(nk, MAIL, id, user);
    if (m !== null && m.read === 0) {
        m.read = Math.floor(Date.now() / 1000);
        nk.storageWrite([priv(MAIL, id, user, m)]);
    }
    return "{}";
}

// {name, about: one of WARNINGS}. Not for phones.
function rpcPlayerWarn(ctx, logger, nk, payload) {
    needServer(ctx);
    var d = parse(payload);
    if (typeof d.about !== "string" || !WARNINGS.hasOwnProperty(d.about)) {
        fail("warn about one of: " + Object.keys(WARNINGS).join(", "), INVALID);
    }
    var user = findPlayer(nk, d);
    nk.storageWrite([mail(nk, user, "warning", { about: d.about }), record(nk, user, { warned: 1 })]);
    return "{}";
}

// ---------------------------------------------------------------- setup and recovery

function played(totals) {
    return totals === null ? 0 : totals.all.wins + totals.all.losses + totals.all.draws;
}

// Asked at each launch. `code` is the hash of the current recovery code, so the phone can tell
// whether the code it remembers still works. "" = none made yet.
function rpcSetupGet(ctx, logger, nk, payload) {
    var user = needUser(ctx);
    var code = readOne(nk, RECOVERY, "current", user);
    return JSON.stringify({
        setup: readOne(nk, SETUP, "main", user), name: namesOf(nk, [user])[user] || "",
        played: played(readOne(nk, TOTALS, "main", user)), code: code === null ? "" : code.hash
    });
}

function rpcSetupSave(ctx, logger, nk, payload) {
    var user = needUser(ctx);
    var d = parse(payload);
    var setup = { look: choices(d.look), arena: choices(d.arena), weapon: smallInt(d.weapon), ability: smallInt(d.ability) };
    nk.storageWrite([priv(SETUP, "main", user, setup)]);
    return "{}";
}

function newCode(nk) {
    var out = "";
    while (out.length < CODE_LEN) {
        var b = new Uint8Array(nk.secureRandomBytes(32));
        for (var i = 0; i < b.length && out.length < CODE_LEN; i++) {
            if (b[i] < 240) {  // 240 = 8 * 30, so every letter is equally likely
                out += ALPHABET.charAt(b[i] % 30);
            }
        }
    }
    return out;
}

// A new code replaces the old one. Only a hash is stored, so nobody can read the code back.
function rpcRecoveryCreate(ctx, logger, nk, payload) {
    var user = needUser(ctx);
    var old = readOne(nk, RECOVERY, "current", user);
    var code = newCode(nk);
    var hash = nk.sha256Hash(code);
    nk.storageWrite([priv(RECOVERY, "current", user, { hash: hash }), priv(RECOVERY, hash, NOBODY, { user: user })]);
    if (old !== null) {
        nk.storageDelete([{ collection: RECOVERY, key: old.hash, userId: NOBODY }]);
    }
    return JSON.stringify({ code: code.match(/.{4}/g).join("-") });
}

// The new phone (signed in to its own fresh account) sends the code and a new random ID.
// The ID is linked to the old account, and the phone then signs in with it.
function rpcRecoveryRedeem(ctx, logger, nk, payload) {
    var caller = needUser(ctx);
    var d = parse(payload);
    var keys = ["tries:" + caller, "tries:" + nk.sha256Hash(String(ctx.clientIp))];
    var used = [nk.localcacheGet(keys[0], 0), nk.localcacheGet(keys[1], 0)];
    if (used[0] >= TRIES || used[1] >= TRIES_ADDRESS) {
        fail("too many tries, wait a while", TOO_MANY);
    }
    if (typeof d.new_id !== "string" || !/^[0-9a-f]{64}$/.test(d.new_id) || typeof d.code !== "string") {
        fail("bad request", INVALID);
    }
    var hash = nk.sha256Hash(d.code.toUpperCase().replace(/[^A-Z0-9]/g, ""));
    var hit = readOne(nk, RECOVERY, hash, NOBODY);
    var current = hit === null ? null : readOne(nk, RECOVERY, "current", hit.user);
    if (current === null || current.hash !== hash) {  // the owner's record decides: a replaced code never works
        nk.localcachePut(keys[0], used[0] + 1, WAIT_SEC);
        nk.localcachePut(keys[1], used[1] + 1, WAIT_SEC);
        fail("wrong code", NOT_FOUND);
    }
    nk.linkDevice(hit.user, d.new_id);
    return JSON.stringify({ name: namesOf(nk, [hit.user])[hit.user] || "" });
}

// Everything about the player goes, at once and for good. Their matches stay for the opponents
// and for checking bugs, without saying who it was. Safe to repeat if it stops half way.
function rpcAccountDelete(ctx, logger, nk, payload) {
    var user = needUser(ctx);
    // Both sides of a match have the same history key, so this only touches this player's opponents.
    nk.sqlExec("UPDATE storage o SET value = o.value || '{\"opponent\": \"\"}'::jsonb FROM storage mine"
        + " WHERE mine.collection = 'history' AND mine.user_id = $1::uuid AND o.collection = 'history' AND o.key = mine.key"
        + " AND o.user_id <> mine.user_id AND o.value->>'opponent' = $2", [user, user]);
    nk.sqlExec("UPDATE storage m SET value = replace(m.value::text, $2, $3)::jsonb FROM storage mine"
        + " WHERE mine.collection = 'history' AND mine.user_id = $1::uuid AND m.collection = 'match'"
        + " AND m.key = mine.value->>'match'", [user, user, NOBODY]);
    var code = readOne(nk, RECOVERY, "current", user);
    if (code !== null) {
        nk.storageDelete([{ collection: RECOVERY, key: code.hash, userId: NOBODY }]);
    }
    nk.accountDeleteId(user, false);  // takes the sign-in IDs, setup, totals and history along, and signs every phone out
    return "{}";
}

// ---------------------------------------------------------------- matches

function hex(buffer) {
    var b = new Uint8Array(buffer), out = "";
    for (var i = 0; i < b.length; i++) {
        out += (b[i] < 16 ? "0" : "") + b[i].toString(16);
    }
    return out;
}

// Proof for the match server of who this player is and what they play with. It says only what this
// server has saved, so a phone can't claim another account or gear. Works once, for a minute.
function rpcMatchTicket(ctx, logger, nk, payload) {
    var user = needUser(ctx);
    var ban = banOf(nk, user);
    if (ban.online > 0) {
        return JSON.stringify({ suspended: true, text: suspendedText(ban.about, ban.online) });
    }
    var setup = readOne(nk, SETUP, "main", user);
    if (setup === null) {
        fail("no setup saved yet", NOT_FOUND);
    }
    var now = Math.floor(Date.now() / 1000);
    var body = nk.base64UrlEncode(JSON.stringify({
        account: user, name: publicNames(nk, [user])[user] || "", look: setup.look, arena: setup.arena, weapon: setup.weapon, ability: setup.ability,
        made: now, until: now + TICKET_SEC, id: hex(nk.secureRandomBytes(16))
    }), false);
    return JSON.stringify({ ticket: body + "." + hex(nk.hmacSha256Hash(body, ctx.env.ticket_key)) });
}

// Calls below come from the match server, which signs in with a private key instead of an account.
function needServer(ctx) {
    if (ctx.userId) {
        fail("not available", DENIED);
    }
}

function count(v, max) {
    if (typeof v !== "number" || v % 1 !== 0 || v < 0 || v > max) {
        fail("bad result", INVALID);
    }
    return v;
}

function emptyScore() {
    return { wins: 0, losses: 0, draws: 0, abandoned: 0 };
}

// {id, players: [account, account], weapons, abilities, outcome: p1|p2|draw|abandoned, ticks,
//  left: [tick or -1, ...], ended, sim, hash, desyncs, recording?}
// Everything about one match is written together or not at all, and only the first time.
function rpcMatchResult(ctx, logger, nk, payload) {
    needServer(ctx);
    var d = parse(payload, 65536);
    var arrays = Array.isArray(d.players) && Array.isArray(d.weapons) && Array.isArray(d.abilities) && Array.isArray(d.left);
    if (!arrays || !/^[0-9a-f]{32}$/.test(d.id) || !UUID.test(d.players[0]) || !UUID.test(d.players[1]) || d.players[0] === d.players[1]
        || ["p1", "p2", "draw", "abandoned"].indexOf(d.outcome) < 0) {
        fail("bad result", INVALID);
    }
    var ended = count(d.ended, 9999999999);
    var match = {
        players: [d.players[0], d.players[1]], weapons: [count(d.weapons[0], 15), count(d.weapons[1], 15)],
        abilities: [count(d.abilities[0], 15), count(d.abilities[1], 15)], outcome: d.outcome, ticks: count(d.ticks, 1000000),
        left: [count(d.left[0] + 1, 1000001) - 1, count(d.left[1] + 1, 1000001) - 1], ended: ended,
        sim: count(d.sim, 1000000), hash: count(d.hash, 4294967295), desyncs: count(d.desyncs, 1000000)
    };
    for (var attempt = 0; attempt < 5; attempt++) {
        if (readOne(nk, MATCH, d.id, NOBODY) !== null) {
            return JSON.stringify({ repeated: true });
        }
        var writes = [priv(MATCH, d.id, NOBODY, match)];
        writes[0].version = "*";  // only if it doesn't exist yet
        if (d.recording !== null && typeof d.recording === "object") {
            writes.push(priv(RECORDING, d.id, NOBODY, d.recording));
        }
        // An account deleted while the match was on (or while the result waited): leave no trace of it.
        var known = Object.keys(namesOf(nk, d.players));
        match.players = d.players.map(function (id) { return known.indexOf(id) < 0 ? NOBODY : id; });
        for (var p = 0; p < 2; p++) {
            if (match.players[p] === NOBODY) {
                continue;
            }
            var score = match.outcome === "draw" ? "draws" : match.outcome === "abandoned" ? "abandoned" : match.outcome === "p" + (p + 1) ? "wins" : "losses";
            // Counting down makes the newest match sort first.
            writes.push(priv(HISTORY, ("0000000000" + (9999999999 - ended)).slice(-10) + "-" + d.id, match.players[p], {
                match: d.id, opponent: match.players[1 - p] === NOBODY ? "" : match.players[1 - p], result: score, weapon: match.weapons[p], opponent_weapon: match.weapons[1 - p],
                ticks: match.ticks, left: match.left[p] >= 0, ended: ended
            }));
            var now = nk.storageRead([{ collection: TOTALS, key: "main", userId: match.players[p] }]);
            var totals = now.length > 0 ? now[0].value : { all: emptyScore(), weapons: {}, left: 0 };
            var w = String(match.weapons[p]);
            totals.weapons[w] = totals.weapons[w] || emptyScore();
            totals.all[score]++;
            totals.weapons[w][score]++;
            totals.left += match.left[p] >= 0 ? 1 : 0;
            var t = priv(TOTALS, "main", match.players[p], totals);
            t.version = now.length > 0 ? now[0].version : "*";  // refused if another match changed it meanwhile
            writes.push(t);
        }
        try {
            nk.storageWrite(writes);
            // `stop`: suspended while they were playing. The match server lets them have no rematch.
            return JSON.stringify({ repeated: false, stop: match.players.filter(function (id) { return id !== NOBODY && banOf(nk, id).online > 0; }) });
        } catch (e) {
            if (attempt === 4) {
                logger.warn("match %s not saved: %s", d.id, String(e.message || e));
            }
        }
    }
    fail("busy, send it again", UNAVAILABLE);
}

// Once a day: drop what we said we wouldn't keep.
function rpcCleanup(ctx, logger, nk, payload) {
    needServer(ctx);
    var out = {};
    Object.keys(KEEP_DAYS).forEach(function (c) {
        out[c] = nk.sqlExec("DELETE FROM storage WHERE collection = $1 AND create_time < now() - ($2 || ' days')::interval",
            [c, String(KEEP_DAYS[c])]).rowsAffected;
    });
    out.mail = nk.sqlExec("DELETE FROM storage WHERE collection = $1 AND value->>'read' <> '0' AND create_time < now() - ($2 || ' days')::interval",
        [MAIL, String(MAIL_DAYS)]).rowsAffected;
    return JSON.stringify(out);
}

// `opponent` is their name now: "" if they haven't picked one. `deleted` = that account is gone.
function rpcStatsGet(ctx, logger, nk, payload) {
    var user = needUser(ctx);
    var recent = (nk.storageList(user, HISTORY, 20).objects || []).map(function (o) { return o.value; });
    var ids = recent.map(function (m) { return m.opponent; }).filter(function (id) { return id !== ""; });
    var names = publicNames(nk, ids);
    return JSON.stringify({
        totals: readOne(nk, TOTALS, "main", user) || { all: emptyScore(), weapons: {}, left: 0 },
        recent: recent.map(function (m) {
            return {
                match: m.match, opponent: names[m.opponent] || "", deleted: names[m.opponent] === undefined, result: m.result, weapon: m.weapon,
                opponent_weapon: m.opponent_weapon, ticks: m.ticks, left: m.left, ended: m.ended
            };
        })
    });
}

// (Nakama finds functions by reading this block, so each line must name its function directly.)
function InitModule(ctx, logger, nk, initializer) {
    initializer.registerBeforeAuthenticateDevice(beforeDevice);
    initializer.registerRpc("setup_get", rpcSetupGet);
    initializer.registerRpc("setup_save", rpcSetupSave);
    initializer.registerRpc("name_set", rpcNameSet);
    initializer.registerRpc("account_delete", rpcAccountDelete);
    initializer.registerRpc("recovery_create", rpcRecoveryCreate);
    initializer.registerRpc("recovery_redeem", rpcRecoveryRedeem);
    initializer.registerRpc("match_ticket", rpcMatchTicket);
    initializer.registerRpc("stats_get", rpcStatsGet);
    initializer.registerRpc("report_name", rpcReportName);
    initializer.registerRpc("mail_get", rpcMailGet);
    initializer.registerRpc("mail_read", rpcMailRead);
    initializer.registerRpc("mail_delete", rpcMailDelete);
    // For the match server and tools/backend.py only:
    initializer.registerRpc("name_remove", rpcNameRemove);
    initializer.registerRpc("player_warn", rpcPlayerWarn);
    initializer.registerRpc("player_suspend", rpcPlayerSuspend);
    initializer.registerRpc("suspensions_get", rpcSuspensionsGet);
    initializer.registerRpc("reports_get", rpcReportsGet);
    initializer.registerRpc("report_decide", rpcReportDecide);
    initializer.registerRpc("match_result", rpcMatchResult);
    initializer.registerRpc("cleanup", rpcCleanup);

    // Everything Nakama offers that the game doesn't use. Open one only when a feature needs it.
    initializer.registerBeforeGetAccount(refuse);
    initializer.registerBeforeGetMatchmakerStats(refuse);
    initializer.registerBeforeUpdateAccount(refuse);
    initializer.registerBeforeDeleteAccount(refuse);
    initializer.registerBeforeAuthenticateApple(refuse);
    initializer.registerBeforeAuthenticateCustom(refuse);
    initializer.registerBeforeAuthenticate(refuse);
    initializer.registerBeforeSessionRefresh(refuse);
    initializer.registerBeforeGetSubscription(refuse);
    initializer.registerBeforeListSubscriptions(refuse);
    initializer.registerBeforeValidatePurchaseFacebookInstant(refuse);
    initializer.registerBeforeAuthenticateEmail(refuse);
    initializer.registerBeforeAuthenticateFacebook(refuse);
    initializer.registerBeforeAuthenticateFacebookInstantGame(refuse);
    initializer.registerBeforeAuthenticateGameCenter(refuse);
    initializer.registerBeforeAuthenticateGoogle(refuse);
    initializer.registerBeforeAuthenticateSteam(refuse);
    initializer.registerBeforeListChannelMessages(refuse);
    initializer.registerBeforeListFriends(refuse);
    initializer.registerBeforeListFriendsOfFriends(refuse);
    initializer.registerBeforeAddFriends(refuse);
    initializer.registerBeforeDeleteFriends(refuse);
    initializer.registerBeforeBlockFriends(refuse);
    initializer.registerBeforeImportFacebookFriends(refuse);
    initializer.registerBeforeImportSteamFriends(refuse);
    initializer.registerBeforeCreateGroup(refuse);
    initializer.registerBeforeUpdateGroup(refuse);
    initializer.registerBeforeDeleteGroup(refuse);
    initializer.registerBeforeJoinGroup(refuse);
    initializer.registerBeforeLeaveGroup(refuse);
    initializer.registerBeforeAddGroupUsers(refuse);
    initializer.registerBeforeBanGroupUsers(refuse);
    initializer.registerBeforeKickGroupUsers(refuse);
    initializer.registerBeforePromoteGroupUsers(refuse);
    initializer.registerBeforeDemoteGroupUsers(refuse);
    initializer.registerBeforeListGroupUsers(refuse);
    initializer.registerBeforeListUserGroups(refuse);
    initializer.registerBeforeListGroups(refuse);
    initializer.registerBeforeDeleteLeaderboardRecord(refuse);
    initializer.registerBeforeDeleteTournamentRecord(refuse);
    initializer.registerBeforeListLeaderboardRecords(refuse);
    initializer.registerBeforeWriteLeaderboardRecord(refuse);
    initializer.registerBeforeListLeaderboardRecordsAroundOwner(refuse);
    initializer.registerBeforeLinkApple(refuse);
    initializer.registerBeforeLinkCustom(refuse);
    initializer.registerBeforeLink(refuse);
    initializer.registerBeforeLinkDevice(refuse);
    initializer.registerBeforeLinkEmail(refuse);
    initializer.registerBeforeLinkFacebook(refuse);
    initializer.registerBeforeLinkFacebookInstantGame(refuse);
    initializer.registerBeforeLinkGameCenter(refuse);
    initializer.registerBeforeLinkGoogle(refuse);
    initializer.registerBeforeLinkSteam(refuse);
    initializer.registerBeforeListMatches(refuse);
    initializer.registerBeforeListNotifications(refuse);
    initializer.registerBeforeDeleteNotifications(refuse);
    initializer.registerBeforeListStorageObjects(refuse);
    initializer.registerBeforeReadStorageObjects(refuse);
    initializer.registerBeforeWriteStorageObjects(refuse);
    initializer.registerBeforeDeleteStorageObjects(refuse);
    initializer.registerBeforeJoinTournament(refuse);
    initializer.registerBeforeListTournamentRecords(refuse);
    initializer.registerBeforeListTournaments(refuse);
    initializer.registerBeforeWriteTournamentRecord(refuse);
    initializer.registerBeforeListTournamentRecordsAroundOwner(refuse);
    initializer.registerBeforeUnlinkApple(refuse);
    initializer.registerBeforeUnlinkCustom(refuse);
    initializer.registerBeforeUnlink(refuse);
    initializer.registerBeforeUnlinkDevice(refuse);
    initializer.registerBeforeUnlinkEmail(refuse);
    initializer.registerBeforeUnlinkFacebook(refuse);
    initializer.registerBeforeUnlinkFacebookInstantGame(refuse);
    initializer.registerBeforeUnlinkGameCenter(refuse);
    initializer.registerBeforeUnlinkGoogle(refuse);
    initializer.registerBeforeUnlinkSteam(refuse);
    initializer.registerBeforeGetUsers(refuse);
    initializer.registerBeforeValidatePurchaseApple(refuse);
    initializer.registerBeforeValidateSubscriptionApple(refuse);
    initializer.registerBeforeValidatePurchaseGoogle(refuse);
    initializer.registerBeforeValidateSubscriptionGoogle(refuse);
    initializer.registerBeforeValidatePurchaseHuawei(refuse);
    initializer.registerBeforeValidatePurchaseSamsung(refuse);
    initializer.registerBeforeListParties(refuse);
    initializer.registerBeforeEvent(refuse);

    // The same for the live connection (chat, parties, status text).
    initializer.registerRtBefore("ChannelJoin", refuseRt);
    initializer.registerRtBefore("ChannelLeave", refuseRt);
    initializer.registerRtBefore("ChannelMessageSend", refuseRt);
    initializer.registerRtBefore("ChannelMessageUpdate", refuseRt);
    initializer.registerRtBefore("ChannelMessageRemove", refuseRt);
    initializer.registerRtBefore("MatchCreate", refuseRt);
    initializer.registerRtBefore("MatchDataSend", refuseRt);
    initializer.registerRtBefore("MatchJoin", refuseRt);
    initializer.registerRtBefore("MatchLeave", refuseRt);
    initializer.registerRtBefore("MatchmakerAdd", refuseRt);
    initializer.registerRtBefore("MatchmakerRemove", refuseRt);
    initializer.registerRtBefore("PartyCreate", refuseRt);
    initializer.registerRtBefore("PartyJoin", refuseRt);
    initializer.registerRtBefore("PartyLeave", refuseRt);
    initializer.registerRtBefore("PartyPromote", refuseRt);
    initializer.registerRtBefore("PartyAccept", refuseRt);
    initializer.registerRtBefore("PartyRemove", refuseRt);
    initializer.registerRtBefore("PartyClose", refuseRt);
    initializer.registerRtBefore("PartyJoinRequestList", refuseRt);
    initializer.registerRtBefore("PartyMatchmakerAdd", refuseRt);
    initializer.registerRtBefore("PartyMatchmakerRemove", refuseRt);
    initializer.registerRtBefore("PartyDataSend", refuseRt);
    initializer.registerRtBefore("PartyUpdate", refuseRt);
    initializer.registerRtBefore("StatusFollow", refuseRt);
    initializer.registerRtBefore("StatusUnfollow", refuseRt);
    initializer.registerRtBefore("StatusUpdate", refuseRt);
    logger.info("fwso account rules loaded");
}
