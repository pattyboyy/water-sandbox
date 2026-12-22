// Runs the synthesizer on the browser's audio thread.
import { Synth } from './synth.js';
registerProcessor('water', class extends AudioWorkletProcessor {
  constructor() { super(); this.synth = new Synth(sampleRate, (Date.now() & 0xffffff) | 1); this.synth.vol = 0; this.port.onmessage = ({ data }) => { if ('vol' in data) this.synth.vol = data.vol; else this.synth.feed(data); }; }
  process(_, [out]) { this.synth.process(out[0], out[1], out[0].length); return true; }
});
