// Account rules for Flying With Sharp Objects. Runs inside Nakama (its built-in JavaScript, ES5).
// Rules this file enforces (DESIGN.md "Accounts"):
//   - The only way in is a random ID the game made up. No email, Google, Facebook, ...
//   - Phones can't store free text anywhere: no typed names, no chat, no open storage.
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

var INVALID = 3, NOT_FOUND = 5, DENIED = 7, TOO_MANY = 8;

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

function parse(payload) {
    var d = null;
    if (typeof payload === "string" && payload.length <= 4096) {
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

function rpcSetupGet(ctx, logger, nk, payload) {
    return JSON.stringify({ setup: readOne(nk, SETUP, "main", needUser(ctx)) });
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
    return "{}";
}

// (Nakama finds functions by reading this block, so each line must name its function directly.)
function InitModule(ctx, logger, nk, initializer) {
    initializer.registerBeforeAuthenticateDevice(beforeDevice);
    initializer.registerRpc("setup_get", rpcSetupGet);
    initializer.registerRpc("setup_save", rpcSetupSave);
    initializer.registerRpc("recovery_create", rpcRecoveryCreate);
    initializer.registerRpc("recovery_redeem", rpcRecoveryRedeem);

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
