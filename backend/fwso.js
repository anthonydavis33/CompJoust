// Account rules for Flying With Sharp Objects. Runs inside Nakama (its built-in JavaScript, ES5).
// Rules this file enforces (DESIGN.md "Accounts"):
//   - The only way in is a random ID the game made up. No email, Google, Facebook, ...
//   - Phones can store three kinds of text: the player's name, a guild's name and tag, and guild chat. All go through
//     the filter below. Nakama's own chat, groups and storage are closed.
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
var KEEP_DAYS = { match: 90, history: 90, recording: 30, chat: 30, friendly: 1, tourney: 60, tourney_run: 60 };
var TICKET_SEC = 60;

// Players type their name. If we remove one, they get "First Second 1234" from these words until they type
// another, so every pair must be harmless.
var FIRST = "Bold Bouncy Brave Breezy Bright Calm Cheery Clever Cosmic Daring Dizzy Eager Epic Fancy Fearless Fierce Frosty Gentle Giddy Golden Happy Jolly Keen Kind Lively Loyal Lucky Merry Mighty Nimble Noble Peppy Plucky Polite Quick Quiet Royal Rusty Silly Sleepy Snowy Speedy Stormy Sturdy Sunny Swift Witty Zippy".split(" ");
var SECOND = "Arrow Badger Banner Bard Bear Castle Comet Dragon Eagle Falcon Feather Finch Fox Gander Goose Griffin Hawk Heron Jester Kestrel Kite Lantern Lion Llama Lynx Meteor Moose Otter Owl Panda Parrot Pegasus Phoenix Pigeon Puffin Quill Raven Robin Rocket Shield Sparrow Stork Swan Tiger Toucan Turtle Wolf Wyvern".split(" ");
var BAD_NUMBERS = /69|666|88|420|911|1312|8008/;

var REMOVED = "removed_name"; // no owner, key = nameKey: names we took away, which nobody may take again
var FINE = "fine_name";       // no owner, key = nameKey: names we looked at and allowed; reports about them are ignored
var REPORT = "report";        // owned by the reported player, key = nameKey: {name, by: [reporters, hashed], first, hidden}
var RECORD = "record";        // one per player who was in trouble: {removed, warned, suspended, chats}. Mail can be deleted; this can't
var BAN = "ban";              // {online, about, name, chat}: until when they can't play online / choose their own name / write in chat; 0 = they can
var FOREVER = 9999999999;

var GUILD = "guild";           // no owner, key = guild id: see "guilds"
var MEMBER = "guild_member";   // one per player who is in a guild or has asked to join one: {guild, asked}
var CLAIM = "guild_claim";     // no owner, key = "guild." or "tag." + nameKey: {guild} that has it
var CHAT = "chat";             // {text, hidden?: reported by several, fine?: we allowed it}
var BLOCK = "block";           // owned by who blocks, key = the account they blocked
var FRIENDLY = "friendly";     // challenges: see "friendly matches"
var GUILD_MOST = 30, ASKS_MOST = 30, GUILD_NAME_MAX = 20;
// Against guilds made in bulk by one person or a program:
var MAKE_MATCHES = 5, MAKE_DAYS = 7;   // finished online matches before you can make one, and days between two of your own
var ALONE_DAYS = 14, QUIET_DAYS = 14;  // closed after so long with one member; left out of the list after so long without a match
var GUILD_KINDS = 4, GUILD_LANGS = 7;  // how many the phone offers (GuildPages.KINDS, LANGS)
var GOALS = [10, 25, 50, 100, 200, 350, 500];
var CALL_SEC = 120;            // how long a challenge waits for an answer
var CHAT_MAX = 200;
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
var BAD_TAGS = rot13("xxx ff uuu shx sxx shp spx nfm qvx pxf avt atn shd dhz gjg cqb wnc wrj").concat(["1488", "h8", "dev", "bot"]);  // [BOT] is ours: the Tourney's bots wear it
var LOOKALIKE = { a: "a4", b: "b8", e: "e3", g: "g9", i: "i1l", l: "l1", o: "o0", s: "s5z", t: "t7", u: "uv" };
// Names that would pass for us or for a word the game itself shows in place of a name.
var OURS = ["admin", "administrator", "mod", "moderator", "official", "staff", "support", "developer", "system", "bot", "you", "opponent",
    "dummy", "player", "player1", "player2", "deletedplayer", "unnamedplayer", "flyingwithsharpobjects", "fwso"];

var UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
var INVALID = 3, NOT_FOUND = 5, TAKEN = 6, DENIED = 7, TOO_MANY = 8, UNAVAILABLE = 14;
var BAD_TAG = 11, TAG_TAKEN = 10;  // the same as INVALID and TAKEN, but about a guild's tag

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

// Lists inside a value we read are Nakama's own, and adding to a nested one gets lost or doubled. Copy before changing.
function plain(value) {
    return JSON.parse(JSON.stringify(value));
}

function readOne(nk, collection, key, userId) {
    var r = nk.storageRead([{ collection: collection, key: key, userId: userId }]);
    return r.length > 0 ? plain(r[0].value) : null;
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

function nameAllowed(name, most) {
    if (typeof name !== "string" || name.length < NAME_MIN || name.length > (most || NAME_MAX) || !/^[A-Za-z0-9]+([ _.\-][A-Za-z0-9]+)*$/.test(name)) {
        return false;
    }
    if (!/[A-Za-z]/.test(name) || name.replace(/[^0-9]/g, "").length > 6) {  // a phone number, say
        return false;
    }
    var low = name.toLowerCase(), joined = low.replace(/[^a-z0-9]/g, "");
    if (/^(www|https?)\b|[.](com|net|org|gg|io|tv|me|co|uk)$|1488/.test(low) || OURS.map(nameKey).indexOf(nameKey(name)) >= 0) {
        return false;
    }
    if (ANYWHERE.some(function (w) { return new RegExp(wordPattern(w)).test(joined); })) {
        return false;
    }
    // "BigFoot 99" is the words big, foot and 99. Single letters in a row are read together ("a s s").
    var words = name.replace(/([a-z])([A-Z])/g, "$1 $2").toLowerCase().split(/[^a-z0-9]+/).concat(low.split(/[^a-z0-9]+/));
    return cleanWords(words.concat(spacedOut(low)));
}

function spacedOut(low) {
    return (low.match(/\b[a-z0-9]([ _.\-][a-z0-9])+\b/g) || []).map(function (run) { return run.replace(/[^a-z0-9]/g, ""); });
}

function cleanWords(words) {
    return !words.some(function (word) {
        if (/^tilt(s|ed|ing)?$/.test(word)) {  // a jousting word; the look-alike rule reads its L as an I
            return false;
        }
        var bare = word.replace(/^[0-9]+|[0-9]+$/g, "");
        return INSIDE.concat(ANYWHERE).some(function (w) { return new RegExp(wordPattern(w)).test(word); }) || WHOLE.some(function (w) {
            var whole = new RegExp("^" + wordPattern(w) + "s?$");
            return whole.test(word) || whole.test(bare);
        });
    });
}

// Chat: the same words, but looked for word by word, because sentences run into each other. Latin letters
// only, since the filter can't read others. No links, email addresses or phone numbers.
function chatAllowed(text) {
    if (text.length < 1 || text.length > CHAT_MAX || !/^[\x20-\x7e\u00a1-\u024f\u2013\u2014\u2018\u2019\u201c\u201d\u2026\u20ac]+$/.test(text)) {
        return false;
    }
    var low = text.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
    if (/https?:|www\.|\S@\S|\b[a-z0-9\-]+\s?(\.|\(dot\)|\sdot\s)\s?(com|net|org|gg|io|tv|me|co|uk|ly|app|xyz|link|info)\b/.test(low) || /[0-9]([\s().+\-]*[0-9]){6,}/.test(low)) {
        return false;
    }
    // Someone in trouble must be able to say so to their friends.
    var words = low.replace(/\bsuicid(e|al)\b/g, "").split(/[^a-z0-9]+/).concat(spacedOut(low));
    return cleanWords(words.filter(function (w) { return /[a-z]/.test(w); }));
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
    return { removed: r.removed || 0, warned: r.warned || 0, suspended: r.suspended || 0, chats: r.chats || 0 };
}

// ---------------------------------------------------------------- suspensions

// What's in force now. One that has run out counts as 0. They can always sign in, read Mail and play bots.
function banOf(nk, user) {
    var b = readOne(nk, BAN, "main", user) || { online: 0, about: "", name: 0, chat: 0 }, now = Date.now() / 1000;
    return { online: b.online > now ? b.online : 0, about: b.about, name: b.name > now ? b.name : 0, chat: b.chat > now ? b.chat : 0 };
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

// {name or account, days, about: cheating | trading (no online play) or chat (no writing)}. days: 1 or more, -1 = for good, 0 = end every
// suspension now, including the one on their name. Not for phones.
function rpcPlayerSuspend(ctx, logger, nk, payload) {
    needServer(ctx);
    var d = parse(payload), days = d.days;
    if (typeof days !== "number" || days % 1 !== 0 || days < -1 || days > 3650) {
        fail("days must be 1 to 3650", INVALID);
    }
    if (days !== 0 && ["cheating", "trading", "chat"].indexOf(d.about) < 0) {
        fail("suspend for one of: cheating, trading, chat", INVALID);
    }
    var user = findPlayer(nk, d), ban = banOf(nk, user);
    if (days === 0) {
        if (ban.online === 0 && ban.name === 0 && ban.chat === 0) {
            fail("that player isn't suspended", NOT_FOUND);
        }
        nk.storageWrite([priv(BAN, "main", user, { online: 0, about: "", name: 0, chat: 0 }), mail(nk, user, "ended", { online: ban.online > 0, name: ban.name > 0, chat: ban.chat > 0 })]);
        return "{}";
    }
    var end = days === -1 ? FOREVER : seconds() + days * 86400;
    if (d.about === "chat") {
        ban.chat = end;
        nk.storageWrite([priv(BAN, "main", user, ban), mail(nk, user, "muted", { until: end }), record(nk, user, { suspended: 1 })]);
        return "{}";
    }
    ban.online = end;
    ban.about = d.about;
    nk.storageWrite([priv(BAN, "main", user, ban), mail(nk, user, "suspended", { about: d.about, until: ban.online }), record(nk, user, { suspended: 1 })]);
    return "{}";
}

// Everyone who is suspended now. Not for phones.
function rpcSuspensionsGet(ctx, logger, nk, payload) {
    needServer(ctx);
    var rows = nk.sqlQuery("SELECT user_id::text AS account FROM storage WHERE collection = $1 AND greatest((value->>'online')::bigint, (value->>'name')::bigint, (value->>'chat')::bigint)"
        + " > extract(epoch FROM now()) ORDER BY update_time DESC LIMIT 200", [BAN]);
    var names = namesOf(nk, rows.map(function (r) { return r.account; }));
    return JSON.stringify({
        players: rows.map(function (r) {
            var b = banOf(nk, r.account);
            return {
                account: r.account, name: names[r.account] || "", online: b.online > 0 ? until(b.online).trim() : "",
                about: b.online > 0 ? WARNINGS[b.about].what : "", named: b.name > 0 ? until(b.name).trim() : "", muted: b.chat > 0 ? until(b.chat).trim() : ""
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
    var match = readOne(nk, MATCH, d.match, NOBODY);
    if (match === null || match.players.indexOf(user) < 0) {  // not saved yet, too old, or not theirs
        fail("no such match", NOT_FOUND);
    }
    limited(nk, "reports", user, REPORTS_MOST, WAIT_SEC);
    var other = match.players[1 - match.players.indexOf(user)], key = nameKey(d.name);
    var them = other === NOBODY ? [] : nk.usersGetId([other]);
    // Deleted, renamed since, or a name we gave or have allowed: nothing to look at.
    if (them.length === 0 || them[0].username !== "n." + key || readOne(nk, FINE, key, NOBODY) !== null) {
        return "{}";
    }
    addReport(nk, user, other, other, key, function () { return { kind: "name", name: them[0].displayName }; }, function () { return [mail(nk, other, "name_checking", {})]; });
    return "{}";
}

// Counts `user` once in the report `key` owned by `owner` (`about` is what the reporter is hashed with, so
// one person's reports can't be linked). `first()` makes its contents; `hide()` gives the writes for the
// report that reaches HIDE_AT. True = this was that one.
function addReport(nk, user, about, owner, key, first, hide) {
    var who = nk.sha256Hash(about + ":" + user);
    for (var attempt = 0; attempt < 5; attempt++) {
        var old = nk.storageRead([{ collection: REPORT, key: key, userId: owner }]), r = old.length > 0 ? old[0].value : first();
        if (old.length === 0) {
            r.by = [];
            r.first = seconds();
            r.hidden = false;
        }
        if (r.by.indexOf(who) >= 0 || r.by.length >= 100) {
            return false;
        }
        r.by.push(who);
        var w = priv(REPORT, key, owner, r), now = !r.hidden && r.by.length >= HIDE_AT;
        w.version = old.length > 0 ? old[0].version : "*";  // refused if another report came in meanwhile
        r.hidden = r.hidden || now;
        try {
            nk.storageWrite([w].concat(now ? hide() : []));
            return now;
        } catch (e) {
            // try again
        }
    }
    fail("busy, try again", UNAVAILABLE);
}

function guildReportKey(id, g) {
    return "guild." + id + "." + nameKey(g.name) + "." + nameKey(g.tag);
}

// A guild's name or tag: {guild} from the list, or {match, tag} for the tag an opponent showed.
function rpcReportGuild(ctx, logger, nk, payload) {
    var user = needUser(ctx), d = parse(payload), id = String(d.guild);
    limited(nk, "reports", user, REPORTS_MOST, WAIT_SEC);
    if (typeof d.match === "string") {
        var match = /^[0-9a-f]{32}$/.test(d.match) ? readOne(nk, MATCH, d.match, NOBODY) : null;
        if (match === null || match.players.indexOf(user) < 0) {
            fail("no such match", NOT_FOUND);
        }
        id = guildOf(nk, match.players[1 - match.players.indexOf(user)]);
    } else if (!/^[0-9a-f]{32}$/.test(id)) {
        fail("bad request", INVALID);
    }
    var g = id === "" ? null : readOne(nk, GUILD, id, NOBODY);
    if (g === null || (typeof d.match === "string" && g.tag !== d.tag) || readOne(nk, FINE, guildReportKey(id, g), NOBODY) !== null) {
        return "{}";
    }
    var key = guildReportKey(id, g);
    if (addReport(nk, user, id, NOBODY, key, function () { return { kind: "guild", guild: id, name: g.name, tag: g.tag }; }, function () { return []; })) {
        changeGuild(nk, id, function (now) {
            if (guildReportKey(id, now) !== key) {
                return {};
            }
            now.hidden = true;
            return { writes: [mail(nk, find(now.members, "role", LEADER).id, "guild_checking", {})] };
        });
    }
    return "{}";
}

// What's waiting for us, most reported first. Not for phones.
function rpcReportsGet(ctx, logger, nk, payload) {
    needServer(ctx);
    var rows = nk.sqlQuery("SELECT user_id::text AS account, key, value::text AS value FROM storage WHERE collection = $1"
        + " ORDER BY jsonb_array_length(value->'by') DESC, create_time LIMIT 100", [REPORT]);
    return JSON.stringify({
        reports: rows.map(function (row) {
            var r = JSON.parse(row.value), rec = recordOf(nk, row.account), kind = r.kind || "name";
            var g = kind === "guild" ? readOne(nk, GUILD, r.guild, NOBODY) : null;
            return {
                kind: kind, text: r.text || "", around: r.around || [], tag: r.tag || "", chats: rec.chats,
                account: row.account, key: row.key, name: r.name, reports: r.by.length, hidden: r.hidden, first: r.first,
                current: kind === "guild" ? g !== null && guildReportKey(r.guild, g) === row.key : kind === "chat" || ownerOf(nk, "n." + row.key) === row.account, removed: rec.removed, warned: rec.warned, suspended: rec.suspended
            };
        })
    });
}

// {account, key, what: fine | remove | warn (remove and warn) | lock30 | lock (remove, and no name of
// their own for 30 days or for good) | mute7 | mute (chat: delete it, and no writing for 7 days or for
// good)}. Not for phones.
function rpcReportDecide(ctx, logger, nk, payload) {
    needServer(ctx);
    var d = parse(payload), what = d.what, key = String(d.key), user = String(d.account);
    if (["fine", "remove", "warn", "lock30", "lock", "mute7", "mute"].indexOf(what) < 0 || !UUID.test(user)) {
        fail("bad request", INVALID);
    }
    var r = readOne(nk, REPORT, key, user);
    if (r === null) {
        fail("already decided", NOT_FOUND);
    }
    var gone = [{ collection: REPORT, key: key, userId: user }];
    if (r.kind === "chat") {
        return decideChat(nk, user, key, what, gone);
    }
    if (r.kind === "guild") {
        return decideGuild(nk, r, key, what, gone);
    }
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

function decideChat(nk, user, key, what, gone) {
    var row = { collection: CHAT, key: key.slice(5), userId: user }, value = readOne(nk, CHAT, row.key, user);
    if (what === "fine") {
        nk.multiUpdate([], value === null ? [] : [priv(CHAT, row.key, user, { text: value.text, fine: true })], gone);
        return "{}";
    }
    var writes = [record(nk, user, { chats: 1, warned: what === "warn" ? 1 : 0, suspended: what.slice(0, 4) === "mute" ? 1 : 0 })];
    if (what.slice(0, 4) === "mute") {
        var ban = banOf(nk, user);
        ban.chat = what === "mute" ? FOREVER : Math.max(ban.chat, seconds() + 7 * 86400);
        writes.push(priv(BAN, "main", user, ban), mail(nk, user, "muted", { until: ban.chat }));
    } else {
        writes.push(what === "warn" ? mail(nk, user, "warning", { about: "chat" }) : mail(nk, user, "chat_removed", {}));
    }
    nk.multiUpdate([], writes, gone.concat(value === null ? [] : [row]));
    return "{}";
}

// Taking a guild's name away takes its tag too: we can't tell which one was meant. It gets a name from our
// words and no tag until the leader picks new ones. With `warn` the leader is warned as well.
function decideGuild(nk, r, key, what, gone) {
    var blocked = [priv(REMOVED, "guild." + nameKey(r.name), NOBODY, {})].concat(r.tag === "" ? [] : [priv(REMOVED, "tag." + nameKey(r.tag), NOBODY, {})]);
    if (what !== "fine" && what !== "remove" && what !== "warn") {
        fail("bad request", INVALID);
    }
    var g = readOne(nk, GUILD, r.guild, NOBODY);
    if (g === null || guildReportKey(r.guild, g) !== key) {  // gone, or renamed by themselves
        nk.multiUpdate([], what === "fine" ? [priv(FINE, key, NOBODY, {})] : blocked, gone);
        return "{}";
    }
    var given = "";
    changeGuild(nk, r.guild, function (now) {
        if (guildReportKey(r.guild, now) !== key) {
            fail("busy, try again", UNAVAILABLE);
        }
        var leader = find(now.members, "role", LEADER).id, old = { name: now.name, tag: now.tag };
        now.hidden = false;
        if (what === "fine") {
            return { writes: [priv(FINE, key, NOBODY, {})].concat(r.hidden ? [mail(nk, leader, "guild_fine", {})] : []), deletes: gone };
        }
        var b = new Uint8Array(nk.secureRandomBytes(4));
        given = FIRST[b[0] % FIRST.length] + " " + SECOND[b[1] % SECOND.length] + " " + (100 + (b[2] * 256 + b[3]) % 900);
        now.name = given;
        now.tag = "";
        var writes = blocked.concat(claimWrites(now, r.guild, old), [mail(nk, leader, "guild_removed", { name: given })]);
        if (what === "warn") {
            writes.push(mail(nk, leader, "warning", { about: "guild" }), record(nk, leader, { warned: 1 }));
        }
        return { writes: writes, deletes: gone.concat(claims(old)) };
    });
    return JSON.stringify(given === "" ? {} : { name: given });
}

// ---------------------------------------------------------------- mail

// What we warn players about. The person sending one picks from these, so no message is written by hand.
var WARNINGS = {
    name: { title: "A warning about your name", what: "using a name that breaks our rules", next: "we may stop you from choosing your own name" },
    cheating: { title: "A warning about cheating", what: "cheating in online matches", next: "we may stop you from playing online" },
    trading: { title: "A warning about fixed matches", what: "agreeing with someone else who wins a match", next: "we may stop you from playing online" },
    chat: { title: "A warning about your messages", what: "writing something in guild chat that breaks our rules", next: "we may stop you from writing in chat" },
    guild: { title: "A warning about your guild's name", what: "a guild name or tag that breaks our rules", next: "we may stop you from choosing names" }
};

// Messages that never change.
var NOTES = {
    guild_in: ["You're in!", "The guild you asked to join has accepted you. Open the Guild tab to say hello."],
    guild_no: ["Your request to join a guild", "The guild you asked to join didn't accept you this time. There are more guilds in the Guild tab, or you can make your own."],
    guild_out: ["You're no longer in your guild", "The guild's leader or an officer removed you. You can join another guild or make your own in the Guild tab."],
    guild_lead: ["You now lead your guild", "You're the new leader. You can change the guild's name and banner, choose officers and decide who joins."],
    guild_closed: ["Your guild has closed", "Nobody else joined your guild for two weeks, so we closed it and its name is free again.\n\nYou can join another guild in the Guild tab, or try again with a new one."],
    guild_checking: ["We're checking your guild's name", "Some players told us your guild's name or tag isn't OK. Other players can't see them until we've looked.\n\nYou don't have to do anything. We'll write to you when we've decided."],
    guild_fine: ["Your guild's name is fine", "We checked your guild's name and tag, and they're OK. Everyone can see them again.\n\nSorry for the trouble."],
    chat_removed: ["We removed a message", "One of your messages in guild chat broke our rules, so we took it away.\n\nPlease keep the chat friendly for everyone."]
};

// Written here and not in the app, so a text can be changed or added without a new build.
// Never repeat a removed name.
function mailText(m) {
    if (NOTES.hasOwnProperty(m.kind)) {
        return { title: NOTES[m.kind][0], text: NOTES[m.kind][1] };
    }
    if (m.kind === "tourney") {
        var th = ["1st", "2nd", "3rd", "4th", "5th"][m.place - 1], won = m.place === 1 && m.of > 1 && m.points > 0;
        return { title: won ? "Your guild won its Grand Tourney!" : "The Grand Tourney is over", text: "Your guild "
            + (m.of > 1 ? "came " + th + " of " + m.of + " with " : "scored ") + m.points + " points" + (won ? " and wins a trophy" : "") + ".\n\nThat's "
            + m.xp + " towards your guild's next level. Thank you for playing! The next Tourney opens on Monday." };
    }
    if (m.kind === "guild_removed") {
        return { title: "We changed your guild's name", text: "Your guild's name or tag broke our rules, so we took both away. The guild is now called "
            + m.name + ".\n\nYou can choose a new name and tag in the Guild tab." };
    }
    if (m.kind === "muted") {
        return { title: "You can't write in guild chat" + (m.until === FOREVER ? " any more" : " for a while"), text: "You can't write in guild chat" + until(m.until)
            + ". The reason is " + WARNINGS.chat.what + ".\n\nYou can still read the chat and play." };
    }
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
        return { title: "Your suspension is over", text: "We ended it early. " + [m.online ? "You can play online again." : "",
            m.name ? "You can choose your own name again, in Profile." : "", m.chat ? "You can write in guild chat again." : ""].filter(function (s) { return s !== ""; }).join(" ") };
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

// ---------------------------------------------------------------- the Event

// One queue whose rules change every few days (UTC). The rules themselves are in the game (shared/events.gd), with the same calendar.
var EVENTS = ["onehit", "lava", "moon", "lucky"], EVENT_DAYS = 2, EVENT = "event";

// {id, left: seconds until it changes}. A set one (event_set, for trying things out) stays until it's taken back.
function eventNow(nk) {
    var now = seconds(), span = EVENT_DAYS * 86400, set = readOne(nk, EVENT, "main", NOBODY);
    return { id: set !== null ? set.id : EVENTS[Math.floor(now / span) % EVENTS.length], left: span - now % span };
}

// {id}, or {} to go back to the calendar. Not for phones.
function rpcEventSet(ctx, logger, nk, payload) {
    needServer(ctx);
    var id = parse(payload).id;
    if (id === undefined) {
        nk.storageDelete([{ collection: EVENT, key: "main", userId: NOBODY }]);
    } else if (EVENTS.indexOf(id) < 0) {
        fail("bad request", INVALID);
    } else {
        nk.storageWrite([priv(EVENT, "main", NOBODY, { id: id })]);
    }
    return JSON.stringify(eventNow(nk));
}

function rpcMailGet(ctx, logger, nk, payload) {
    var user = needUser(ctx), out = [];
    (nk.storageList(user, MAIL, MAIL_MOST).objects || []).forEach(function (o) {
        var t = mailText(o.value);
        if (t !== null) {
            out.push({ id: o.key, title: t.title, text: t.text, sent: o.value.sent, read: o.value.read > 0 });
        }
    });
    return JSON.stringify({ mail: out, guild: guildNews(nk, user), event: eventNow(nk) });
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

// ---------------------------------------------------------------- guilds

// A guild is one record with everyone in it, always changed with its version, so two people joining or
// leaving at once can't undo each other. Each player has one MEMBER record: that's why nobody can be in
// two guilds. Phones never see account IDs; they get `m`, a random code per member.
//   {name, tag, open, banner, members: [{id, m, role, joined, quiet}], asks: [{id, m}], hidden, extra: {week, wins}}
var LEADER = 2, OFFICER = 1;

function seconds() {
    return Math.floor(Date.now() / 1000);
}

function guildOf(nk, user) {  // the id of the guild they're in, or ""
    var m = readOne(nk, MEMBER, "main", user);
    return m !== null && !m.asked ? m.guild : "";
}

function needGuild(nk, user) {
    var id = guildOf(nk, user);
    if (id === "") {
        fail("not in a guild", NOT_FOUND);
    }
    return id;
}

function find(list, field, value) {
    for (var i = 0; i < list.length; i++) {
        if (list[i][field] === value) {
            return list[i];
        }
    }
    return null;
}

// Reads the guild, lets `change(g)` alter it, and saves it together with the {writes, deletes} that returns.
// Starts over if someone else changed it meanwhile. An empty guild is removed.
function changeGuild(nk, id, change) {
    for (var attempt = 0; attempt < 10; attempt++) {
        var o = nk.storageRead([{ collection: GUILD, key: id, userId: NOBODY }]);
        if (o.length === 0) {
            fail("no such guild", NOT_FOUND);
        }
        var g = plain(o[0].value), more = change(g) || {}, writes = more.writes || [], deletes = more.deletes || [];
        g.alone = g.members.length === 1 ? g.alone || seconds() : 0;  // since when it has had one member
        if (g.members.length === 0) {
            deletes.push({ collection: GUILD, key: id, userId: NOBODY, version: o[0].version });
            g.asks.forEach(function (a) { deletes.push({ collection: MEMBER, key: "main", userId: a.id }); });
            deletes = deletes.concat(claims(g));
        } else {
            var w = priv(GUILD, id, NOBODY, g);
            w.version = o[0].version;
            writes.push(w);
        }
        try {
            nk.multiUpdate([], writes, deletes);
        } catch (e) {
            continue;
        }
        if (g.members.length === 0) {
            nk.sqlExec("DELETE FROM storage WHERE collection IN ($1, $2) AND key LIKE $3", [CHAT, REPORT, "%" + id + "%"]);
        }
        return g;
    }
    fail("busy, try again", UNAVAILABLE);
}

// Names and tags have one owner each, like players' names.
function claims(g) {
    var out = [{ collection: CLAIM, key: "guild." + nameKey(g.name), userId: NOBODY }];
    if (g.tag !== "") {
        out.push({ collection: CLAIM, key: "tag." + nameKey(g.tag), userId: NOBODY });
    }
    return out;
}

function claimWrites(g, id, old) {
    var had = old === null ? [] : claims(old).map(function (c) { return c.key; });
    return claims(g).filter(function (c) { return had.indexOf(c.key) < 0; }).map(function (c) {
        var w = priv(CLAIM, c.key, NOBODY, { guild: id });
        w.version = "*";  // refused if another guild has it
        return w;
    });
}

function checkTitles(nk, name, tag) {
    if (!nameAllowed(name, GUILD_NAME_MAX)) {
        fail("name not allowed", INVALID);
    }
    var low = String(tag).toLowerCase();
    if (typeof tag !== "string" || !/^[A-Z0-9]{2,4}$/.test(tag) || !/[A-Z]/.test(tag) || !cleanWords([low])
        || BAD_TAGS.indexOf(low) >= 0 || OURS.indexOf(low) >= 0) {
        fail("tag not allowed", BAD_TAG);
    }
    if (readOne(nk, REMOVED, "guild." + nameKey(name), NOBODY) !== null) {
        fail("name not allowed", INVALID);
    }
    if (readOne(nk, REMOVED, "tag." + nameKey(tag), NOBODY) !== null) {
        fail("tag not allowed", BAD_TAG);
    }
}

function checkFree(nk, id, name, tag) {
    var n = readOne(nk, CLAIM, "guild." + nameKey(name), NOBODY), t = readOne(nk, CLAIM, "tag." + nameKey(tag), NOBODY);
    if (n !== null && n.guild !== id) {
        fail("name taken", TAKEN);
    }
    if (t !== null && t.guild !== id) {
        fail("tag taken", TAG_TAKEN);
    }
}

function bannerOf(d) {
    var b = d && typeof d === "object" ? d : {};
    var n = function (v) { return typeof v === "number" && v % 1 === 0 && v >= 0 && v < 64 ? v : fail("bad banner", INVALID); };
    return { symbol: n(b.symbol), pattern: n(b.pattern), a: n(b.a), b: n(b.b) };
}

function newMember(nk, user, role) {
    return { id: user, m: hex(nk.secureRandomBytes(4)), role: role, joined: seconds(), quiet: 0 };
}

// Counts against one limit, so nobody can flood us. Fails when it's used up.
function limited(nk, what, user, most, sec) {
    var used = nk.localcacheGet(what + ":" + user, 0);
    if (used >= most) {
        fail("too many, wait a while", TOO_MANY);
    }
    nk.localcachePut(what + ":" + user, used + 1, sec);
}

function mayName(nk, user) {
    var locked = banOf(nk, user).name;
    return locked > 0 ? JSON.stringify({ stop: "You can't name a guild" + until(locked) + "." }) : "";
}

// Why this player can't make a guild right now, or "".
function makeStop(nk, user) {
    var locked = banOf(nk, user).name;
    if (locked > 0) {
        return "You can't name a guild" + until(locked) + ".";
    }
    var left = MAKE_MATCHES - played(readOne(nk, TOTALS, "main", user));
    if (left > 0) {
        return "Finish " + left + (left < MAKE_MATCHES ? " more" : "") + " online match" + (left === 1 ? "" : "es") + " to make a guild. You can join one right away.";
    }
    var made = readOne(nk, MEMBER, "made", user), wait = made === null ? 0 : Math.ceil((made.at + MAKE_DAYS * 86400 - seconds()) / 86400);
    return wait > 0 ? "You can make one guild a week. Next one in " + wait + (wait === 1 ? " day." : " days.") : "";
}

function choice(v, most) {
    return typeof v === "number" && v >= 0 && v < most ? Math.floor(v) : 0;
}

// {name, tag, open, kind, lang, banner}. Codes as for a player's name; 12 / 6 with "tag" in the message are about the tag.
function rpcGuildMake(ctx, logger, nk, payload) {
    var user = needUser(ctx), d = parse(payload);
    if (guildOf(nk, user) !== "") {
        fail("already in a guild", DENIED);
    }
    var stop = makeStop(nk, user);
    if (stop !== "") {
        return JSON.stringify({ stop: stop });
    }
    limited(nk, "names", user, NAME_TRIES, WAIT_SEC);
    var g = { name: d.name, tag: d.tag, open: d.open === true, kind: choice(d.kind, GUILD_KINDS), lang: choice(d.lang, GUILD_LANGS), active: seconds(), alone: seconds(),
        banner: bannerOf(d.banner), members: [newMember(nk, user, LEADER)], asks: [],
        hidden: false, extra: { week: 0, wins: 0 } };
    checkBanner(g.banner, 1);
    checkTitles(nk, g.name, g.tag);
    cancelAsk(nk, user);
    var id = hex(nk.secureRandomBytes(16));
    checkFree(nk, id, g.name, g.tag);
    var member = priv(MEMBER, "main", user, { guild: id, asked: false });
    member.version = "*";
    try {
        nk.storageWrite([priv(GUILD, id, NOBODY, g), member, priv(MEMBER, "made", user, { at: seconds() })].concat(claimWrites(g, id, null)));
    } catch (e) {
        checkFree(nk, id, g.name, g.tag);  // someone took it this very moment?
        fail("busy, try again", UNAVAILABLE);
    }
    return "{}";
}

// {name, tag, open, banner}: the leader changes any of it.
function rpcGuildEdit(ctx, logger, nk, payload) {
    var user = needUser(ctx), d = parse(payload), id = needGuild(nk, user), banner = bannerOf(d.banner);
    changeGuild(nk, id, function (g) {
        needRole(g, user, LEADER);
        checkBanner(banner, levelOf(g));
        var old = { name: g.name, tag: g.tag }, out = {};
        if (d.name !== g.name || d.tag !== g.tag) {
            var stop = mayName(nk, user);
            if (stop !== "") {
                fail("not allowed to name a guild", DENIED);
            }
            limited(nk, "names", user, NAME_TRIES, WAIT_SEC);
            checkTitles(nk, d.name, d.tag);
            checkFree(nk, id, d.name, d.tag);
            g.name = d.name;
            g.tag = d.tag;
            g.hidden = false;
            var now = claims(g).map(function (c) { return c.key; });
            out = { writes: claimWrites(g, id, old), deletes: claims(old).filter(function (c) { return now.indexOf(c.key) < 0; }) };
        }
        g.open = d.open === true;
        g.kind = choice(d.kind, GUILD_KINDS);
        g.lang = choice(d.lang, GUILD_LANGS);
        g.banner = banner;
        return out;
    });
    return "{}";
}

function needRole(g, user, least) {
    var me = find(g.members, "id", user);
    if (me === null || me.role < least) {
        fail("not allowed", DENIED);
    }
    return me;
}

function titles(g) {  // as everyone sees them: hidden while we check a reported name
    var level = levelOf(g), b = g.banner;
    return { name: g.hidden ? "" : g.name, tag: g.hidden ? "" : g.tag, level: level, trophies: g.trophies || 0,
        banner: { symbol: b.symbol, pattern: b.pattern, a: b.a, b: b.b, trim: level >= GOLD_LEVEL ? 2 : level >= SILVER_LEVEL ? 1 : 0 }, open: g.open, size: g.members.length,
        kind: g.kind || 0, lang: g.lang || 0, days: Math.floor((seconds() - (g.active || seconds())) / 86400) };  // days since a member's last online match
}

// {search, kind, lang, now}: up to 30 guilds. First those with room, then those that played this week, then the
// biggest. `now`: only those you can join at once. Quiet guilds only turn up when you search for their name.
function rpcGuildList(ctx, logger, nk, payload) {
    limited(nk, "lists", needUser(ctx), 60, 60);
    var d = parse(payload), pick = function (v) { return typeof v === "number" && v >= 0 ? String(Math.floor(v)) : ""; };
    var q = String(d.search || "").replace(/[^A-Za-z0-9 .\-]/g, "").slice(0, GUILD_NAME_MAX);
    var rows = nk.sqlQuery("SELECT key, value::text AS value FROM storage WHERE collection = $1 AND value->>'hidden' = 'false'"
        + " AND (value->>'name' ILIKE $2 OR value->>'tag' ILIKE $3) AND ($5 = '' OR COALESCE(value->>'kind', '0') = $5) AND ($6 = '' OR COALESCE(value->>'lang', '0') = $6)"
        + " AND ($7 = '' OR (value->>'open' = 'true' AND jsonb_array_length(value->'members') < $4::int))"
        + " AND ($2 <> '%%' OR COALESCE((value->>'active')::bigint, $8::bigint) >= $8::bigint) ORDER BY jsonb_array_length(value->'members') >= $4::int,"
        + " COALESCE((value->>'active')::bigint, 0) < $9::bigint, jsonb_array_length(value->'members') DESC, create_time LIMIT 30",
        [GUILD, "%" + q + "%", q + "%", String(GUILD_MOST), pick(d.kind), pick(d.lang), d.now === true ? "1" : "",
            String(seconds() - QUIET_DAYS * 86400), String(seconds() - 7 * 86400)]);
    return JSON.stringify({ guilds: rows.map(function (r) { var t = titles(JSON.parse(r.value)); t.id = r.key; return t; }), most: GUILD_MOST });
}

function cancelAsk(nk, user) {
    var m = readOne(nk, MEMBER, "main", user);
    if (m === null || !m.asked) {
        return;
    }
    var gone = [{ collection: MEMBER, key: "main", userId: user }];
    try {
        changeGuild(nk, m.guild, function (g) {
            g.asks = g.asks.filter(function (a) { return a.id !== user; });
            return { deletes: gone };
        });
    } catch (e) {
        if (e.code !== NOT_FOUND) {
            throw e;
        }
        nk.storageDelete(gone);
    }
}

// {guild} -> {state: "in" or "asked"}
function rpcGuildJoin(ctx, logger, nk, payload) {
    var user = needUser(ctx), id = String(parse(payload).guild), state = "in";
    if (!/^[0-9a-f]{32}$/.test(id)) {
        fail("bad request", INVALID);
    }
    limited(nk, "joins", user, 30, WAIT_SEC);
    if (guildOf(nk, user) !== "") {
        fail("already in a guild", DENIED);
    }
    cancelAsk(nk, user);
    tourneyTick(nk);  // this week's groups are made before anyone new comes in
    changeGuild(nk, id, function (g) {
        if (readOne(nk, MEMBER, "main", user) !== null) {
            fail("already in a guild", DENIED);
        }
        state = g.open ? "in" : "asked";
        if (g.open ? g.members.length >= GUILD_MOST : g.asks.length >= ASKS_MOST) {
            fail("full", TOO_MANY);
        }
        (g.open ? g.members : g.asks).push(g.open ? newMember(nk, user, 0) : { id: user, m: hex(nk.secureRandomBytes(4)) });
        var w = priv(MEMBER, "main", user, { guild: id, asked: !g.open });
        w.version = "*";
        return { writes: [w] };
    });
    return JSON.stringify({ state: state });
}

// Takes one member out of `g`. Their wins this week stay with the guild. A leader is followed by the
// highest role, then whoever has been there longest.
function takeOut(nk, g, member) {
    var week = weekStart(), left = winsOf(nk, [member], week)[member.id] || 0;
    g.extra = { week: week, wins: (g.extra.week === week ? g.extra.wins : 0) + left };
    g.members = g.members.filter(function (x) { return x.m !== member.m; });
    var out = { deletes: [{ collection: MEMBER, key: "main", userId: member.id }], writes: [] };
    if (member.role === LEADER && g.members.length > 0) {
        var next = g.members.slice().sort(function (a, b) { return b.role - a.role || a.joined - b.joined; })[0];
        next.role = LEADER;
        out.writes.push(mail(nk, next.id, "guild_lead", {}));
    }
    return out;
}

function leaveGuild(nk, user) {
    cancelAsk(nk, user);
    var id = guildOf(nk, user);
    if (id !== "") {
        changeGuild(nk, id, function (g) {
            var me = find(g.members, "id", user);
            return me === null ? { deletes: [{ collection: MEMBER, key: "main", userId: user }] } : takeOut(nk, g, me);
        });
    }
}

// Also takes back a request to join.
function rpcGuildLeave(ctx, logger, nk, payload) {
    leaveGuild(nk, needUser(ctx));
    return "{}";
}

// {m, what}: accept and refuse are for people asking to join; the rest for members. Officers can't touch
// each other or the leader.
function rpcGuildAct(ctx, logger, nk, payload) {
    var user = needUser(ctx), d = parse(payload), what = d.what;
    changeGuild(nk, needGuild(nk, user), function (g) {
        var me = needRole(g, user, OFFICER);
        if (what === "accept" || what === "refuse") {
            var ask = find(g.asks, "m", d.m);
            if (ask === null) {
                fail("no longer asking", NOT_FOUND);
            }
            g.asks = g.asks.filter(function (a) { return a.m !== d.m; });
            if (what === "refuse") {
                return { deletes: [{ collection: MEMBER, key: "main", userId: ask.id }], writes: [mail(nk, ask.id, "guild_no", {})] };
            }
            if (g.members.length >= GUILD_MOST) {
                fail("full", TOO_MANY);
            }
            g.members.push(newMember(nk, ask.id, 0));
            return { writes: [priv(MEMBER, "main", ask.id, { guild: guildOf(nk, user), asked: false }), mail(nk, ask.id, "guild_in", {})] };
        }
        var them = find(g.members, "m", d.m);
        if (them === null) {
            fail("no longer a member", NOT_FOUND);
        }
        if (them.role >= me.role || (["promote", "demote", "lead"].indexOf(what) >= 0 && me.role !== LEADER)) {
            fail("not allowed", DENIED);
        }
        if (what === "kick") {
            var out = takeOut(nk, g, them);
            out.writes.push(mail(nk, them.id, "guild_out", {}));
            return out;
        } else if (what === "promote" || what === "demote") {
            them.role = what === "promote" ? OFFICER : 0;
        } else if (what === "lead") {
            them.role = LEADER;
            me.role = OFFICER;
            return { writes: [mail(nk, them.id, "guild_lead", {})] };
        } else if (what === "quiet" || what === "unquiet") {
            them.quiet = what === "quiet" ? seconds() + 86400 : 0;
        } else {
            fail("bad request", INVALID);
        }
    });
    return "{}";
}

// Weeks start on Monday, 00:00 UTC. (1970 began on a Thursday.)
function weekStart(at) {
    var day = Math.floor((at || seconds()) / 86400);
    return (day - (day + 3) % 7) * 86400;
}

// {account: online wins this week, since they joined}. Friendly matches don't count.
function winsOf(nk, members, week) {
    var out = {}, list = members.map(function (m) { return { id: m.id, since: Math.max(week, m.joined) }; });
    nk.sqlQuery("SELECT h.user_id::text AS account, count(*)::int AS wins FROM jsonb_to_recordset($1::jsonb) AS m(id uuid, since bigint)"
        + " JOIN storage h ON h.collection = 'history' AND h.user_id = m.id WHERE h.value->>'result' = 'wins' AND h.value->>'friendly' IS NULL AND h.value->>'bot' IS NULL"
        + " AND (h.value->>'ended')::bigint >= m.since GROUP BY h.user_id", [JSON.stringify(list)]).forEach(function (r) { out[r.account] = Number(r.wins); });
    return out;
}

// Everything the guild screen shows. {state: none | asked | in, ...}
function rpcGuildGet(ctx, logger, nk, payload) {
    var user = needUser(ctx), mine = readOne(nk, MEMBER, "main", user);
    var g = mine === null ? null : readOne(nk, GUILD, mine.guild, NOBODY);
    if (g === null) {
        return JSON.stringify({ state: "none", stop: makeStop(nk, user) });
    }
    if (mine.asked) {
        return JSON.stringify({ state: "asked", guild: titles(g), stop: makeStop(nk, user) });
    }
    var me = find(g.members, "id", user), week = weekStart(), wins = winsOf(nk, g.members, week);
    var names = publicNames(nk, g.members.concat(me.role > 0 ? g.asks : []).map(function (x) { return x.id; }));
    var total = (g.extra.week === week ? g.extra.wins : 0) + g.members.reduce(function (n, x) { return n + (wins[x.id] || 0); }, 0);
    var guild = titles(g);
    if (me.role === LEADER) {  // the leader still sees a hidden name
        guild.name = g.name;
        guild.tag = g.tag;
    }
    return JSON.stringify({
        xp: { have: (g.xp || 0) - xpFor(guild.level), need: guild.level < LEVEL_MOST ? xpFor(guild.level + 1) - xpFor(guild.level) : 0 },
        tourney: tourneyBrief(nk, mine.guild),
        state: "in", guild: guild, role: me.role, most: GUILD_MOST, week: { wins: total, goal: goalFor(total), ends: week + 7 * 86400 },
        members: g.members.map(function (x) {
            return { m: x.m, name: names[x.id] || "", role: x.role, wins: wins[x.id] || 0, me: x.id === user, quiet: x.quiet > seconds(),
                online: nk.localcacheGet("seen:" + x.id, false) };
        }).sort(function (a, b) { return b.role - a.role || b.wins - a.wins; }),
        asks: me.role > 0 ? g.asks.map(function (x) { return { m: x.m, name: names[x.id] || "" }; }) : []
    });
}

// The next step to reach. It only depends on wins, so a new member never moves the goal away.
function goalFor(wins) {
    for (var i = 0; i < GOALS.length; i++) {
        if (wins < GOALS[i]) {
            return GOALS[i];
        }
    }
    return (Math.floor(wins / 500) + 1) * 500;
}

// What the menu needs to know every few seconds: sent along with the Mail.
function guildNews(nk, user) {
    nk.localcachePut("seen:" + user, true, 45);
    var id = guildOf(nk, user), out = { last: "", asks: 0, call: null };
    if (id === "") {
        return out;
    }
    var blocked = blocksOf(nk, user);
    out.last = (chatRows(nk, id, 10).filter(function (r) { return r.account !== user && !blocked[r.account] && !r.value.hidden; })[0] || { id: "" }).id;
    var g = readOne(nk, GUILD, id, NOBODY), me = g === null ? null : find(g.members, "id", user);
    out.asks = me !== null && me.role > 0 ? g.asks.length : 0;
    var call = readOne(nk, FRIENDLY, "in", user);
    if (call !== null && !call.taken && call.at > seconds() - CALL_SEC && !blocked[call.from]) {
        out.call = { room: call.room, name: publicNames(nk, [call.from])[call.from] || "" };
    }
    return out;
}

// ---------------------------------------------------------------- guild levels

// Experience only ever grows: from online wins (not against your own guild) and from Tourneys. A level brings
// looks for the banner and an emote, never anything that helps in a match. The phone's list: GuildPages.LEVELS.
var WIN_XP = 10, WIN_XP_WEEK = 1000, LEVEL_MOST = 20;
var BANNER_LEVELS = { symbol: { 12: 2, 13: 4, 14: 6, 15: 7, 16: 10, 17: 12, 18: 15 }, pattern: { 5: 5, 6: 8 } };
var CHEER_LEVEL = 3, SILVER_LEVEL = 5, GOLD_LEVEL = 10;

function xpFor(level) {  // needed in all to reach it: 0, 200, 600, 1200, 2000 ...
    return 100 * level * (level - 1);
}

function levelOf(g) {
    var level = 1;
    while (level < LEVEL_MOST && (g.xp || 0) >= xpFor(level + 1)) {
        level++;
    }
    return level;
}

function checkBanner(b, level) {
    if (["symbol", "pattern"].some(function (k) { return (BANNER_LEVELS[k][b[k]] || 1) > level; })) {
        fail("not unlocked yet", DENIED);
    }
}

// ---------------------------------------------------------------- Grand Tourney

// Guild against guild, every week (UTC): sign up Monday to Wednesday, play Thursday to Sunday. Guilds race in
// groups of up to 5. Each member has 2 runs a day; a run is 3 matches, one with each weapon. Only a guild's best
// 10 runs a day count, so small guilds can win. Records:
//   tourney / "<week>.g.<guild>"   a guild's entry: {guild, size, last, group}
//   tourney / "<week>.groups"      {groups: [[guild, ...], ...], made, done}: written once, when the week's play begins
//   tourney_run / "<week>"         one per player: {guild, runs: [{day, games: [{w, r, p, bot}]}]}
// Nobody has to be awake for it: whoever looks first after Thursday or Sunday midnight does the work.
var TOURNEY = "tourney", RUN = "tourney_run", CLOCK = "tourney_clock";
var PLAY_FROM = 3, GROUP_MOST = 5, RUNS_A_DAY = 2, BEST_RUNS = 10, RUN_WEAPONS = [0, 1, 3], SWEEP = 100, LAST_CALL = 180;
var RUN_POINTS = { wins: 100, draws: 70, losses: 40, abandoned: 0 };
var PLACE_XP = [500, 300, 200, 100, 100];

// The Tourney's clock. tools/backend.py can move it ahead, to try a whole week in minutes.
function tourneyTime(nk, at) {
    var c = readOne(nk, CLOCK, "main", NOBODY);
    return (at || seconds()) + (c === null ? 0 : c.shift);
}

function dayOf(t) {  // 0 = Monday
    return Math.floor((t - weekStart(t)) / 86400);
}

function groupsOf(nk, week) {
    var key = week + ".groups", have = readOne(nk, TOURNEY, key, NOBODY);
    if (have !== null) {
        return have;
    }
    var entries = nk.sqlQuery("SELECT s.value::text AS value FROM storage s JOIN storage g ON g.collection = $3 AND g.key = s.value->>'guild'"
        + " WHERE s.collection = $1 AND s.key LIKE $2", [TOURNEY, week + ".g.%", GUILD]).map(function (r) { return JSON.parse(r.value); });
    // Rivals of about the same strength: how it went last time, then size.
    entries.sort(function (a, b) { return b.last - a.last || b.size - a.size || (a.guild < b.guild ? -1 : 1); });
    var many = Math.ceil(entries.length / GROUP_MOST), out = { groups: [], made: seconds(), done: entries.length === 0 }, writes = [], from = 0;
    for (var i = 0; i < many; i++) {
        var size = Math.floor(entries.length / many) + (i < entries.length % many ? 1 : 0);
        out.groups.push(entries.slice(from, from + size).map(function (e) {
            e.group = i;
            writes.push(priv(TOURNEY, week + ".g." + e.guild, NOBODY, e));
            return e.guild;
        }));
        from += size;
    }
    var mark = priv(TOURNEY, key, NOBODY, out);
    mark.version = "*";  // two at once: the second one uses what the first made
    try {
        nk.storageWrite(writes.concat([mark]));
        return out;
    } catch (e) {
        have = readOne(nk, TOURNEY, key, NOBODY);
        if (have === null) {
            fail("busy, try again", UNAVAILABLE);
        }
        return have;
    }
}

function runPoints(run) {
    var sum = run.games.reduce(function (n, x) { return n + x.p; }, 0);
    return sum + (run.games.length === RUN_WEAPONS.length && run.games.every(function (x) { return x.r === "wins"; }) ? SWEEP : 0);
}

// {guild id: {points, players: [{id, points}]}}
function tourneyScores(nk, week, guilds) {
    var out = {}, days = {};
    guilds.forEach(function (id) { out[id] = { points: 0, players: [] }; days[id] = {}; });
    nk.sqlQuery("SELECT user_id::text AS account, value::text AS value FROM storage WHERE collection = $1 AND key = $2"
        + " AND value->>'guild' IN (SELECT jsonb_array_elements_text($3::jsonb))", [RUN, String(week), JSON.stringify(guilds)]).forEach(function (r) {
        var rec = JSON.parse(r.value), all = 0;
        rec.runs.forEach(function (run) {
            var p = runPoints(run), d = days[rec.guild];
            d[run.day] = (d[run.day] || []).concat([p]);
            all += p;
        });
        out[rec.guild].players.push({ id: r.account, points: all });
    });
    guilds.forEach(function (id) {
        Object.keys(days[id]).forEach(function (d) {
            days[id][d].sort(function (a, b) { return b - a; }).slice(0, BEST_RUNS).forEach(function (p) { out[id].points += p; });
        });
        out[id].players.sort(function (a, b) { return b.points - a.points; });
    });
    return out;
}

// Weeks that are over: places, experience, trophies and a Mail to everyone who played. Safe to run twice, or to stop
// half way: a guild remembers the last week it was paid for.
function settleTourneys(nk) {
    var now = weekStart(tourneyTime(nk));
    nk.sqlQuery("SELECT key FROM storage WHERE collection = $1 AND key LIKE '%.groups' AND value->>'done' = 'false' ORDER BY key", [TOURNEY]).forEach(function (row) {
        var week = Number(row.key.split(".")[0]);
        if (week >= now) {
            return;
        }
        var all = readOne(nk, TOURNEY, row.key, NOBODY);
        all.groups.forEach(function (ids) {
            var scores = tourneyScores(nk, week, ids);
            ids.forEach(function (id) {
                var mine = scores[id].points, place = 1 + ids.filter(function (o) { return scores[o].points > mine; }).length;
                var xp = mine === 0 ? 0 : Math.floor(mine / 10) + (ids.length > 1 ? PLACE_XP[place - 1] : 0);
                try {
                    changeGuild(nk, id, function (g) {
                        if (g.tourney && g.tourney.week >= week) {
                            return {};
                        }
                        g.tourney = { week: week, points: mine, place: place, of: ids.length };
                        g.xp = (g.xp || 0) + xp;
                        g.trophies = (g.trophies || 0) + (place === 1 && mine > 0 && ids.length > 1 ? 1 : 0);
                        return { writes: scores[id].players.filter(function (p) { return find(g.members, "id", p.id) !== null; }).map(function (p) {
                            return mail(nk, p.id, "tourney", { place: place, of: ids.length, points: mine, xp: xp });
                        }) };
                    });
                } catch (e) {
                    if (e.code !== NOT_FOUND) {  // the guild has closed since
                        throw e;
                    }
                }
            });
        });
        all.done = true;
        nk.storageWrite([priv(TOURNEY, row.key, NOBODY, all)]);
    });
}

// Whatever is due: make this week's groups, pay out past weeks.
function tourneyTick(nk) {
    var t = tourneyTime(nk);
    if (dayOf(t) >= PLAY_FROM) {
        groupsOf(nk, weekStart(t));
    }
    if (!nk.localcacheGet("tourney:" + weekStart(t), false)) {
        settleTourneys(nk);
        nk.localcachePut("tourney:" + weekStart(t), true, 600);
    }
    return t;
}

// The entry this player plays for this week, or null: their guild signed up and they were in it when play began.
function tourneyEntry(nk, user, t) {
    var guild = guildOf(nk, user), week = weekStart(t), g = guild === "" ? null : readOne(nk, GUILD, guild, NOBODY);
    var entry = g === null || dayOf(t) < PLAY_FROM ? null : readOne(nk, TOURNEY, week + ".g." + guild, NOBODY);
    return entry === null || find(g.members, "id", user).joined > groupsOf(nk, week).made ? null : entry;
}

// The run a next match would belong to. {day, games} (perhaps not in rec.runs yet), or null when today's are used up.
// A run begun yesterday can still be finished; it counts for its own day.
function openRun(rec, day) {
    var last = rec.runs[rec.runs.length - 1];
    if (last && last.games.length < RUN_WEAPONS.length) {
        return last;
    }
    return rec.runs.filter(function (r) { return r.day === day; }).length < RUNS_A_DAY ? { day: day, games: [] } : null;
}

function mayPlay(rec, day, weapon) {
    var run = openRun(rec, day);
    return run !== null && RUN_WEAPONS.indexOf(weapon) >= 0 && find(run.games, "w", weapon) === null ? run : null;
}

// For a ticket: {guild, group}. Fails if this player can't play this weapon now.
function tourneySeat(nk, user, weapon) {
    var t = tourneyTick(nk), entry = tourneyEntry(nk, user, t), week = weekStart(t);
    if (entry === null || t > week + 7 * 86400 - LAST_CALL || mayPlay(readOne(nk, RUN, String(week), user) || { runs: [] }, dayOf(t), weapon) === null) {
        fail("not in the Tourney now", NOT_FOUND);
    }
    return { guild: entry.guild, group: week + "." + entry.group };
}

// The write that adds one match to a player's run, or null if it doesn't count.
function tourneyGame(nk, user, weapon, result, bot, ended) {
    var t = tourneyTime(nk, ended), week = weekStart(t), entry = tourneyEntry(nk, user, t);
    if (entry === null) {
        return null;
    }
    var had = nk.storageRead([{ collection: RUN, key: String(week), userId: user }]);
    var rec = had.length > 0 ? plain(had[0].value) : { guild: entry.guild, runs: [] }, run = mayPlay(rec, dayOf(t), weapon);
    if (run === null) {  // the same weapon on two phones, say
        return null;
    }
    if (run.games.length === 0) {
        rec.runs.push(run);
    }
    run.games.push({ w: weapon, r: result, p: RUN_POINTS[result] / (bot ? 2 : 1), bot: bot });
    var w = priv(RUN, String(week), user, rec);
    w.version = had.length > 0 ? had[0].version : "*";
    return w;
}

// The short version, for the Guild tab.
function tourneyBrief(nk, guild) {
    var t = tourneyTick(nk), week = weekStart(t), day = dayOf(t), signed = readOne(nk, TOURNEY, week + ".g." + guild, NOBODY) !== null;
    return { play: day >= PLAY_FROM, signed: signed, left: week + (day >= PLAY_FROM ? 7 : PLAY_FROM) * 86400 - t };
}

// Officers and the leader, Monday to Wednesday.
function rpcTourneySign(ctx, logger, nk, payload) {
    var user = needUser(ctx), id = needGuild(nk, user), g = readOne(nk, GUILD, id, NOBODY), t = tourneyTick(nk);
    needRole(g, user, OFFICER);
    if (dayOf(t) >= PLAY_FROM) {
        fail("sign-up is over", NOT_FOUND);
    }
    nk.storageWrite([priv(TOURNEY, weekStart(t) + ".g." + id, NOBODY, { guild: id, size: g.members.length, last: g.tourney ? g.tourney.points : 0, group: -1 })]);
    return "{}";
}

function rpcTourneyGet(ctx, logger, nk, payload) {
    var user = needUser(ctx), id = needGuild(nk, user), out = tourneyBrief(nk, id), t = tourneyTime(nk), week = weekStart(t);
    var g = readOne(nk, GUILD, id, NOBODY);
    out.role = find(g.members, "id", user).role;
    out.day = dayOf(t) - PLAY_FROM + 1;
    out.last = g.tourney || null;
    if (!out.play || !out.signed) {
        return JSON.stringify(out);
    }
    var ids = groupsOf(nk, week).groups.filter(function (x) { return x.indexOf(id) >= 0; })[0] || [id], scores = tourneyScores(nk, week, ids);
    out.group = ids.map(function (x) {
        var o = x === id ? g : readOne(nk, GUILD, x, NOBODY), row = o === null ? { name: "Closed guild", tag: "", banner: null } : titles(o);
        return { name: row.name, tag: row.tag, banner: row.banner, points: scores[x].points, players: scores[x].players.length, me: x === id };
    }).sort(function (a, b) { return b.points - a.points; });
    var names = publicNames(nk, scores[id].players.map(function (p) { return p.id; }));
    out.players = scores[id].players.map(function (p) { return { name: names[p.id] || "", points: p.points, me: p.id === user }; });
    var rec = readOne(nk, RUN, String(week), user) || { runs: [] }, day = dayOf(t), run = openRun(rec, day), entry = tourneyEntry(nk, user, t);
    var today = rec.runs.filter(function (r) { return r.day === day; }).length;
    out.late = entry === null;  // joined after play began
    out.run = run !== null ? run.games : rec.runs[rec.runs.length - 1].games;
    out.points = runPoints({ games: out.run });
    out.open = run !== null && entry !== null;
    out.runs = Math.max(0, RUNS_A_DAY - today) + (run !== null && run.games.length > 0 ? 1 : 0);  // left, the open one included
    return JSON.stringify(out);
}

// {to: "sign" | "play" | "day" | "end" | "real"}: moves the clock ahead to the next such moment. Not for phones.
function rpcTourneyClock(ctx, logger, nk, payload) {
    needServer(ctx);
    var to = parse(payload).to, t = tourneyTime(nk), week = weekStart(t), day = dayOf(t), go = t;
    if (to === "real") {  // forgets the weeks that never really happened
        nk.sqlExec("DELETE FROM storage WHERE collection IN ($1, $2, $3)", [TOURNEY, RUN, CLOCK]);
        nk.sqlExec("UPDATE storage SET value = value - 'tourney' WHERE collection = $1", [GUILD]);
        nk.localcacheClear();
        return "{}";
    }
    if (to === "sign" || to === "play") {
        go = to === "sign" ? (day < PLAY_FROM ? t : week + 7 * 86400) : (day >= PLAY_FROM ? t : week + PLAY_FROM * 86400);
    } else if (to === "day" || to === "end") {
        go = to === "day" ? t + 86400 : week + 7 * 86400;
    } else {
        fail("bad request", INVALID);
    }
    nk.storageWrite([priv(CLOCK, "main", NOBODY, { shift: go - seconds() })]);
    tourneyTick(nk);
    return JSON.stringify({ day: dayOf(go), play: dayOf(go) >= PLAY_FROM });
}

// ---------------------------------------------------------------- guild chat

// Each message is one record owned by its writer, so it goes with their account. Key: guild "." time "." random;
// phones get the part after the guild and can only use it in their own.
function chatRows(nk, guild, most) {
    return nk.sqlQuery("SELECT key, user_id::text AS account, value::text AS value FROM storage WHERE collection = $1 AND key LIKE $2 ORDER BY key DESC LIMIT $3::int",
        [CHAT, guild + ".%", most]).map(function (r) { return { id: r.key.slice(33), account: r.account, value: JSON.parse(r.value) }; });
}

function messageOf(nk, guild, id) {
    if (typeof id !== "string" || !/^[0-9]{13}\.[0-9a-f]{8}$/.test(id)) {
        fail("bad request", INVALID);
    }
    var r = nk.sqlQuery("SELECT user_id::text AS account, value::text AS value FROM storage WHERE collection = $1 AND key = $2", [CHAT, guild + "." + id]);
    if (r.length === 0) {
        fail("no such message", NOT_FOUND);
    }
    return { id: id, key: guild + "." + id, account: r[0].account, value: JSON.parse(r[0].value) };
}

// {stamp} -> the last 50 messages, newest first; {same: true} if nothing changed since that stamp.
function rpcChatGet(ctx, logger, nk, payload) {
    var user = needUser(ctx), id = needGuild(nk, user), blocked = blocksOf(nk, user), roles = {}, codes = {};
    (readOne(nk, GUILD, id, NOBODY) || { members: [] }).members.forEach(function (m) { roles[m.id] = m.role; codes[m.id] = m.m; });
    var rows = chatRows(nk, id, 50).filter(function (r) { return r.account === user || (!r.value.hidden && !blocked[r.account]); });
    var writers = rows.map(function (r) { return r.account; }).filter(function (a, i, all) { return all.indexOf(a) === i; });
    var names = publicNames(nk, writers);
    var out = {
        chat: rows.map(function (r) {
            return { id: r.id, m: codes[r.account] || "", name: names[r.account] || "", role: roles[r.account] || 0, mine: r.account === user, text: r.value.text, at: Number(r.id.slice(0, 10)) };
        })
    };
    var stamp = nk.md5Hash(JSON.stringify(out));
    if (parse(payload).stamp === stamp) {
        return JSON.stringify({ same: true });
    }
    out.stamp = stamp;
    return JSON.stringify(out);
}

// {text}. 400 = the filter refused it. {stop: why} = this player can't write now.
function rpcChatSend(ctx, logger, nk, payload) {
    var user = needUser(ctx), id = needGuild(nk, user), text = parse(payload).text;
    var ban = banOf(nk, user), g = readOne(nk, GUILD, id, NOBODY), me = g === null ? null : find(g.members, "id", user);
    if (ban.chat > 0) {
        return JSON.stringify({ stop: "You can't write in guild chat" + until(ban.chat) + "." });
    }
    if (me === null || me.quiet > seconds()) {
        return JSON.stringify({ stop: "Your guild's leader or an officer has muted you for up to a day." });
    }
    text = typeof text === "string" ? text.replace(/\s+/g, " ").trim() : "";
    if (!chatAllowed(text)) {
        fail("message not allowed", INVALID);
    }
    limited(nk, "chatgap", user, 1, 2);
    limited(nk, "chat" + Math.floor(seconds() / 60), user, 12, 61);
    nk.storageWrite([priv(CHAT, id + "." + Date.now() + "." + hex(nk.secureRandomBytes(4)), user, { text: text })]);
    return "{}";
}

// {id}: your own, or as leader or officer one by someone below you.
function rpcChatDelete(ctx, logger, nk, payload) {
    var user = needUser(ctx), id = needGuild(nk, user), msg = messageOf(nk, id, parse(payload).id);
    if (msg.account !== user) {
        var g = readOne(nk, GUILD, id, NOBODY), them = find(g.members, "id", msg.account);
        if (needRole(g, user, OFFICER).role <= (them === null ? 0 : them.role)) {
            fail("not allowed", DENIED);
        }
    }
    nk.storageDelete([{ collection: CHAT, key: msg.key, userId: msg.account }]);
    return "{}";
}

// {id}. The report keeps its own copy with the messages around it, so deleting the message doesn't help.
function rpcChatReport(ctx, logger, nk, payload) {
    var user = needUser(ctx), id = needGuild(nk, user), msg = messageOf(nk, id, parse(payload).id);
    limited(nk, "reports", user, REPORTS_MOST, WAIT_SEC);
    if (msg.account === user || msg.value.fine) {
        return "{}";
    }
    addReport(nk, user, msg.account, msg.account, "chat." + msg.key, function () {
        var rows = chatRows(nk, id, 200).reverse(), at = rows.map(function (r) { return r.id; }).indexOf(msg.id);
        return {
            kind: "chat", name: namesOf(nk, [msg.account])[msg.account] || "", text: msg.value.text,
            around: rows.slice(Math.max(0, at - 5), at + 4).map(function (r) { return { them: r.account === msg.account, it: r.id === msg.id, text: r.value.text }; })
        };
    }, function () {
        msg.value.hidden = true;
        return [priv(CHAT, msg.key, msg.account, msg.value)];
    });
    return "{}";
}

// ---------------------------------------------------------------- blocking

// {account: true} for everyone this player has blocked.
function blocksOf(nk, user) {
    var out = {};
    (nk.storageList(user, BLOCK, 100).objects || []).forEach(function (o) { out[o.key] = true; });
    return out;
}

function blockCode(nk, user, other) {  // for phones, instead of the account ID
    return nk.sha256Hash(user + ":" + other).slice(0, 16);
}

// {m: member} or {id: message} blocks its owner. They aren't told.
function rpcBlockAdd(ctx, logger, nk, payload) {
    var user = needUser(ctx), d = parse(payload), id = needGuild(nk, user), g = readOne(nk, GUILD, id, NOBODY);
    var them = typeof d.m === "string" ? find(g.members, "m", d.m) : { id: messageOf(nk, id, d.id).account };
    if (them === null) {
        fail("no longer a member", NOT_FOUND);
    }
    if (them.id === user || Object.keys(blocksOf(nk, user)).length >= 100) {
        fail("can't block", TOO_MANY);
    }
    nk.storageWrite([priv(BLOCK, them.id, user, {})]);
    return "{}";
}

function rpcBlocksGet(ctx, logger, nk, payload) {
    var user = needUser(ctx), ids = Object.keys(blocksOf(nk, user)), names = publicNames(nk, ids);
    return JSON.stringify({ blocks: ids.map(function (id) { return { who: blockCode(nk, user, id), name: names[id] || "" }; }) });
}

// {who: from blocks_get}
function rpcBlockEnd(ctx, logger, nk, payload) {
    var user = needUser(ctx), who = parse(payload).who;
    var ids = Object.keys(blocksOf(nk, user)).filter(function (id) { return blockCode(nk, user, id) === who; });
    nk.storageDelete(ids.map(function (id) { return { collection: BLOCK, key: id, userId: user }; }));
    return "{}";
}

// ---------------------------------------------------------------- friendly matches

// A challenge is two records with the same `room`: "out" for who asked, "in" for who was asked. Both get a
// ticket for that room, and the match server puts the two tickets of a room together.

// {m} -> {room}
function rpcFriendlyAsk(ctx, logger, nk, payload) {
    var user = needUser(ctx), g = readOne(nk, GUILD, needGuild(nk, user), NOBODY), them = find(g.members, "m", parse(payload).m);
    if (them === null || them.id === user) {
        fail("no longer a member", NOT_FOUND);
    }
    limited(nk, "calls", user, 20, WAIT_SEC);
    var room = hex(nk.secureRandomBytes(16)), at = seconds();
    nk.storageWrite([priv(FRIENDLY, "out", user, { room: room, to: them.id, at: at, state: "asked" }), priv(FRIENDLY, "in", them.id, { room: room, from: user, at: at, taken: false })]);
    return JSON.stringify({ room: room });
}

// {room}: the one who asked cancels, or the other says no.
function rpcFriendlyEnd(ctx, logger, nk, payload) {
    var user = needUser(ctx), room = parse(payload).room, out = readOne(nk, FRIENDLY, "out", user), into = readOne(nk, FRIENDLY, "in", user);
    if (out !== null && out.room === room) {
        var theirs = readOne(nk, FRIENDLY, "in", out.to);
        nk.storageDelete([{ collection: FRIENDLY, key: "out", userId: user }].concat(
            theirs !== null && theirs.room === room ? [{ collection: FRIENDLY, key: "in", userId: out.to }] : []));
    } else if (into !== null && into.room === room) {
        nk.storageDelete([{ collection: FRIENDLY, key: "in", userId: user }]);
        var asked = readOne(nk, FRIENDLY, "out", into.from);
        if (asked !== null && asked.room === room) {
            asked.state = "no";
            nk.storageWrite([priv(FRIENDLY, "out", into.from, asked)]);
        }
    }
    return "{}";
}

// {room} -> {state: asked | yes | no}, for the one who asked. No answer in time counts as no.
function rpcFriendlyGet(ctx, logger, nk, payload) {
    var user = needUser(ctx), out = readOne(nk, FRIENDLY, "out", user);
    var on = out !== null && out.room === parse(payload).room;
    return JSON.stringify({ state: !on || (out.state === "asked" && out.at < seconds() - CALL_SEC) ? "no" : out.state });
}

// For a ticket: may this player enter the room? If they were asked, this is their yes.
function enterRoom(nk, user, room) {
    var out = readOne(nk, FRIENDLY, "out", user), into = readOne(nk, FRIENDLY, "in", user), fresh = seconds() - CALL_SEC;
    if (out !== null && out.room === room && out.state !== "no" && out.at >= fresh) {
        return;
    }
    var asked = into !== null && into.room === room && into.at >= fresh ? readOne(nk, FRIENDLY, "out", into.from) : null;
    if (asked === null || asked.room !== room) {
        fail("challenge over", NOT_FOUND);
    }
    into.taken = true;
    asked.state = "yes";
    nk.storageWrite([priv(FRIENDLY, "in", user, into), priv(FRIENDLY, "out", into.from, asked)]);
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
    leaveGuild(nk, user);
    nk.sqlExec("DELETE FROM storage WHERE (collection = $1 AND key = $2) OR (collection = $3 AND (value->>'from' = $2 OR value->>'to' = $2))", [BLOCK, user, FRIENDLY]);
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
// server has saved, so a phone can't claim another account or gear. Works once, for a minute. {room} for a friendly
// match, {tourney: weapon} for a Tourney match with that weapon.
function rpcMatchTicket(ctx, logger, nk, payload) {
    var user = needUser(ctx);
    var ban = banOf(nk, user);
    if (ban.online > 0) {
        return JSON.stringify({ suspended: true, text: suspendedText(ban.about, ban.online) });
    }
    var setup = readOne(nk, SETUP, "main", user), d = parse(payload), room = d.room, seat = null;
    if (setup === null) {
        fail("no setup saved yet", NOT_FOUND);
    }
    if (room !== undefined) {
        enterRoom(nk, user, room);
    } else if (d.tourney !== undefined) {
        seat = tourneySeat(nk, user, d.tourney);
    }
    var event = room === undefined && d.tourney === undefined && d.event === true ? eventNow(nk).id : "";
    var guild = guildOf(nk, user), g = guild === "" ? null : readOne(nk, GUILD, guild, NOBODY);
    var now = Math.floor(Date.now() / 1000);
    var body = nk.base64UrlEncode(JSON.stringify({
        account: user, name: publicNames(nk, [user])[user] || "", look: setup.look, arena: setup.arena, weapon: seat === null ? setup.weapon : d.tourney, ability: setup.ability,
        tag: g === null ? "" : titles(g).tag, room: room || "", tourney: seat, event: event, banner: g === null ? null : titles(g).banner, cheer: g !== null && levelOf(g) >= CHEER_LEVEL,
        mutes: Object.keys(blocksOf(nk, user)).map(function (id) { return id.replace(/-/g, "").slice(0, 12); }),  // whose phrases not to pass on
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

// Remembers that a guild's members still play, and counts a win over `beaten` ("" = no win) towards its level:
// not within one guild, and only so many a week, so a few friends can't farm it.
function guildPlayed(nk, logger, user, beaten) {
    try {
        var id = guildOf(nk, user), g = id === "" ? null : readOne(nk, GUILD, id, NOBODY), week = weekStart();
        if (g === null) {
            return;
        }
        var had = g.won && g.won.week === week ? g.won.xp : 0;
        var win = beaten !== "" && had < WIN_XP_WEEK && (beaten === NOBODY || guildOf(nk, beaten) !== id);
        if (win || !(g.active > seconds() - 86400)) {
            changeGuild(nk, id, function (now) {
                now.active = seconds();
                if (win) {
                    now.won = { week: week, xp: (now.won && now.won.week === week ? now.won.xp : 0) + WIN_XP };
                    now.xp = (now.xp || 0) + WIN_XP;
                }
            });
        }
    } catch (e) {  // never let it get in the way of saving a match
        logger.warn("guild of %s not marked active: %s", user, String(e.message || e));
    }
}

// {id, players: [account, account], weapons, abilities, outcome: p1|p2|draw|abandoned, ticks,
//  left: [tick or -1, ...], ended, sim, hash, desyncs, recording?, friendly?, tourney?, event?, bot?}
// `bot`: the second player is a bot, with no account.
// Everything about one match is written together or not at all, and only the first time.
function rpcMatchResult(ctx, logger, nk, payload) {
    needServer(ctx);
    var d = parse(payload, 65536);
    if (d.bot === true && Array.isArray(d.players)) {
        d.players = [d.players[0], NOBODY];
    }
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
    if (d.friendly === true) {
        match.friendly = true;  // kept, but not counted in anyone's totals
    }
    if (d.bot === true) {
        match.bot = true;  // the same
    }
    if (d.tourney === true) {
        match.tourney = true;
    }
    if (EVENTS.indexOf(d.event) >= 0) {
        match.event = d.event;  // counts like any match, but not under a weapon: its rules are different
    }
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
                ticks: match.ticks, left: match.left[p] >= 0, ended: ended, friendly: match.friendly, bot: match.bot, tourney: match.tourney, event: match.event  // undefined isn't stored
            }));
            if (match.tourney) {
                var game = tourneyGame(nk, match.players[p], match.weapons[p], match.left[p] >= 0 ? "abandoned" : score, match.bot === true, ended);
                if (game !== null) {
                    writes.push(game);
                }
            }
            if (match.friendly || match.bot) {
                continue;
            }
            var now = nk.storageRead([{ collection: TOTALS, key: "main", userId: match.players[p] }]);
            var totals = now.length > 0 ? plain(now[0].value) : { all: emptyScore(), weapons: {}, left: 0 };
            var w = String(match.weapons[p]);
            totals.all[score]++;
            if (!match.event) {
                totals.weapons[w] = totals.weapons[w] || emptyScore();
                totals.weapons[w][score]++;
            }
            totals.left += match.left[p] >= 0 ? 1 : 0;
            var t = priv(TOTALS, "main", match.players[p], totals);
            t.version = now.length > 0 ? now[0].version : "*";  // refused if another match changed it meanwhile
            writes.push(t);
        }
        try {
            nk.storageWrite(writes);
            if (!match.friendly && match.outcome !== "abandoned") {
                match.players.forEach(function (id, p) {
                    if (id !== NOBODY) {
                        guildPlayed(nk, logger, id, match.outcome === "p" + (p + 1) && !match.bot ? match.players[1 - p] : "");
                    }
                });
            }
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
    tourneyTick(nk);
    Object.keys(KEEP_DAYS).forEach(function (c) {
        out[c] = nk.sqlExec("DELETE FROM storage WHERE collection = $1 AND create_time < now() - ($2 || ' days')::interval",
            [c, String(KEEP_DAYS[c])]).rowsAffected;
    });
    out.mail = nk.sqlExec("DELETE FROM storage WHERE collection = $1 AND value->>'read' <> '0' AND create_time < now() - ($2 || ' days')::interval",
        [MAIL, String(MAIL_DAYS)]).rowsAffected;
    out.guilds = 0;
    nk.sqlQuery("SELECT key FROM storage WHERE collection = $1 AND jsonb_array_length(value->'members') = 1", [GUILD]).forEach(function (r) {
        var closed = false;
        changeGuild(nk, r.key, function (g) {
            closed = g.members.length === 1 && g.alone > 0 && g.alone < seconds() - ALONE_DAYS * 86400;
            if (!closed) {
                return {};
            }
            var last = g.members[0];
            g.members = [];
            return { deletes: [{ collection: MEMBER, key: "main", userId: last.id }], writes: [mail(nk, last.id, "guild_closed", {})] };
        });
        out.guilds += closed ? 1 : 0;
    });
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
                match: m.match, opponent: names[m.opponent] || "", deleted: names[m.opponent] === undefined && m.bot !== true, result: m.result, weapon: m.weapon,
                opponent_weapon: m.opponent_weapon, ticks: m.ticks, left: m.left, ended: m.ended, friendly: m.friendly === true, bot: m.bot === true, tourney: m.tourney === true, event: m.event || ""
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
    initializer.registerRpc("guild_get", rpcGuildGet);
    initializer.registerRpc("guild_list", rpcGuildList);
    initializer.registerRpc("guild_make", rpcGuildMake);
    initializer.registerRpc("guild_edit", rpcGuildEdit);
    initializer.registerRpc("guild_join", rpcGuildJoin);
    initializer.registerRpc("guild_leave", rpcGuildLeave);
    initializer.registerRpc("guild_act", rpcGuildAct);
    initializer.registerRpc("tourney_get", rpcTourneyGet);
    initializer.registerRpc("tourney_sign", rpcTourneySign);
    initializer.registerRpc("chat_get", rpcChatGet);
    initializer.registerRpc("chat_send", rpcChatSend);
    initializer.registerRpc("chat_delete", rpcChatDelete);
    initializer.registerRpc("chat_report", rpcChatReport);
    initializer.registerRpc("report_guild", rpcReportGuild);
    initializer.registerRpc("block_add", rpcBlockAdd);
    initializer.registerRpc("blocks_get", rpcBlocksGet);
    initializer.registerRpc("block_end", rpcBlockEnd);
    initializer.registerRpc("friendly_ask", rpcFriendlyAsk);
    initializer.registerRpc("friendly_end", rpcFriendlyEnd);
    initializer.registerRpc("friendly_get", rpcFriendlyGet);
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
    initializer.registerRpc("tourney_clock", rpcTourneyClock);
    initializer.registerRpc("event_set", rpcEventSet);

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
