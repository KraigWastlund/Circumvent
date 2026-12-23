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
    assert.equal(alertSoundFor(settings, "family"), "custom-1.caf");
    assert.equal(alertSoundFor(settings, "other"), "chime.wav");
    assert.equal(alertSoundFor({}, "other"), "default");
    assert.equal(alertSoundFor(undefined, "other"), "default");
  });

  it("lets a chat use the iPhone's sound when the default is another one", () => {
    assert.equal(alertSoundFor(settings, "work"), "default");
  });

  it("skips deleted custom sounds", () => {
    assert.equal(alertSoundFor(settings, "gone"), "chime.wav");
    assert.equal(alertSoundFor({defaultSound: "custom-x.caf"}, "a"), "default");
  });

  it("ignores anything that isn't a sound file name", () => {
    for (const bad of ["../x.caf", "a.mp3", "", 3, null, {}, ".caf", "a/b.wav", `${"a".repeat(81)}.wav`]) {
      assert.equal(alertSoundFor({chatSounds: {c: bad}, defaultSound: "chime.wav"}, "c"), "chime.wav");
    }
    assert.equal(alertSoundFor({chatSounds: "x", defaultSound: 1, customSounds: []}, "c"), "default");
    assert.equal(alertSoundFor({chatSounds: {}}, "constructor"), "default");
  });
});
