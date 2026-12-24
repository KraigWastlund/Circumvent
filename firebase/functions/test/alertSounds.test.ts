import assert from "node:assert/strict";
import {describe, it} from "node:test";
import {alertSoundFor} from "../src/alertSounds";

describe("alertSoundFor", () => {
  const settings = {
    defaultSound: "chime.wav",
    chatSounds: {family: "custom-1.caf", work: "default", gone: "custom-deleted.caf"},
    customSounds: {"custom-1.caf": {name: "Dog"}},
  };

  it("uses the chat's sound, then the person's default, then the iPhone's", () => {
    assert.equal(alertSoundFor(settings, "family", "brenda"), "custom-1.caf");
    assert.equal(alertSoundFor(settings, "other", "brenda"), "chime.wav");
    assert.equal(alertSoundFor({}, "other", "brenda"), "default");
    assert.equal(alertSoundFor(undefined, "other", "brenda"), "default");
  });

  it("lets a chat use the iPhone's sound when the default is another one", () => {
    assert.equal(alertSoundFor(settings, "work", "brenda"), "default");
  });

  it("skips deleted custom sounds", () => {
    assert.equal(alertSoundFor(settings, "gone", "brenda"), "chime.wav");
    assert.equal(alertSoundFor({defaultSound: "custom-x.caf"}, "a", "brenda"), "default");
  });

  it("ignores anything that isn't a sound file name", () => {
    for (const bad of ["../x.caf", "a.mp3", "", 3, null, {}, ".caf", "a/b.wav", `${"a".repeat(81)}.wav`]) {
      assert.equal(alertSoundFor({chatSounds: {c: bad}, defaultSound: "chime.wav"}, "c", "brenda"), "chime.wav");
    }
    assert.equal(alertSoundFor({chatSounds: "x", defaultSound: 1, customSounds: []}, "c", "brenda"), "default");
    assert.equal(alertSoundFor({chatSounds: {}}, "constructor", "brenda"), "default");
  });

  describe("for one sender", () => {
    const people = {
      ...settings,
      personSounds: {
        brenda: {background: "bell.wav", foreground: "knock.wav"},
        logan: {foreground: "knock.wav"},
        eve: {background: "custom-deleted.caf"},
      },
      chatPersonSounds: {
        family: {
          brenda: {background: "custom-1.caf"},
          logan: {background: "default"},
          eve: {background: "drops.wav"},
        },
        work: {brenda: {foreground: "drops.wav"}, eve: {background: "custom-deleted.caf"}},
      },
    };

    it("uses their sound in every chat, except where the chat has its own for them", () => {
      assert.equal(alertSoundFor(people, "other", "brenda"), "bell.wav");
      assert.equal(alertSoundFor(people, "family", "brenda"), "custom-1.caf");
      assert.equal(alertSoundFor(people, "family", "logan"), "default");
    });

    it("never uses a foreground sound", () => {
      assert.equal(alertSoundFor(people, "work", "brenda"), "bell.wav");
      assert.equal(alertSoundFor(people, "other", "logan"), "chime.wav");
    });

    it("falls back to the chat's sound, then the default", () => {
      assert.equal(alertSoundFor(people, "family", "zoe"), "custom-1.caf");
      assert.equal(alertSoundFor(people, "work", "eve"), "default");
      assert.equal(alertSoundFor(people, "other", "eve"), "chime.wav");
      assert.equal(alertSoundFor(people, "family", "constructor"), "custom-1.caf");
    });

    it("ignores malformed entries", () => {
      for (const bad of [3, "bell.wav", null, [], {background: 1}, {background: "../x.caf"}]) {
        assert.equal(alertSoundFor({
          personSounds: {brenda: bad}, chatPersonSounds: {c: {brenda: bad}, d: bad}, defaultSound: "chime.wav",
        }, "c", "brenda"), "chime.wav");
      }
    });
  });
});
