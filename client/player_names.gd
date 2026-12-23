class_name PlayerNames
extends RefCounted
## The words a player name is made of: "Brave Goose 4821". The player picks the two words; the
## account server adds the number, so every name is different. Nothing is ever typed, so names
## need no filter and can't give away who a child is.
##
## Every pair must be fine for a seven-year-old. No colours, body sizes or rank names, and look out
## for pairs that mean something ("Grand Wizard"). The same lists are in backend/fwso.js, which has the
## last word: add a word there first. Never remove one that players already have.

const FIRST := "Bold Bouncy Brave Breezy Bright Calm Cheery Clever Cosmic Daring Dizzy Eager Epic Fancy Fearless Fierce Frosty Gentle Giddy Golden Happy Jolly Keen Kind Lively Loyal Lucky Merry Mighty Nimble Noble Peppy Plucky Polite Quick Quiet Royal Rusty Silly Sleepy Snowy Speedy Stormy Sturdy Sunny Swift Witty Zippy"
const SECOND := "Arrow Badger Banner Bard Bear Castle Comet Dragon Eagle Falcon Feather Finch Fox Gander Goose Griffin Hawk Heron Jester Kestrel Kite Lantern Lion Llama Lynx Meteor Moose Otter Owl Panda Parrot Pegasus Phoenix Pigeon Puffin Quill Raven Robin Rocket Shield Sparrow Stork Swan Tiger Toucan Turtle Wolf Wyvern"


static func first() -> PackedStringArray:
	return FIRST.split(" ")


static func second() -> PackedStringArray:
	return SECOND.split(" ")


## The two words of a full name ("Brave Goose 4821" or "Brave Goose"), or [] if they aren't ours.
static func words(player_name: String) -> PackedStringArray:
	var w := player_name.split(" ")
	if w.size() < 2 or not w[0] in first() or not w[1] in second():
		return []
	return w.slice(0, 2)


static func random() -> PackedStringArray:
	return [first()[randi() % first().size()], second()[randi() % second().size()]]
