// Runs at document_start in every frame (main document and iframes).
// Generic HTML5 <video> bridge: keeps the page's own <video> playing in place,
// hides overlapping site controls while Stream App's Flutter PlayerControls are
// active, and exposes standard playback, quality, audio and subtitle controls.
// CSP-safe: no innerHTML, no <style> tags, no eval.
(function () {
'use strict';
if (window.__streamAppBridgeInit) return;
window.__streamAppBridgeInit = 1;

var W = window, D = document;
var later = W.setTimeout.bind(W), stopT = W.clearTimeout.bind(W), every = W.setInterval.bind(W), raf = W.requestAnimationFrame.bind(W);
var on = function (t, ev, fn, o) { EventTarget.prototype.addEventListener.call(t, ev, fn, o); };
var frameId = Math.random().toString(36).slice(2, 10);
var startAtSec = Number('__START_AT_SEC__') || 0;
var appEnabled = true;
var fitMode = 'contain';
var V = null, box = null, filled = null, filledFrame = null;
var hid = [], attrs = null, ctl = null, bareSheet = null;
var hasSeekedStart = false;
var live = new Set(), roots = new WeakSet();
var lastStateAt = 0, lastTracksSig = '', refSentSrc = '';
var suppressPageSubs = false;
var selectedPageSubId = null;

// ---------------------------------------------------------------- transport
function send(msg) {
  msg.frameId = frameId;
  var json;
  try { json = JSON.stringify(msg); } catch (e) { return; }
  try {
    if (W.__streamAppPlayer && typeof W.__streamAppPlayer.postMessage === 'function') {
      W.__streamAppPlayer.postMessage(json);
      return;
    }
  } catch (e) {}
  try {
    if (W.chrome && W.chrome.webview && typeof W.chrome.webview.postMessage === 'function') {
      W.chrome.webview.postMessage(msg);
      return;
    }
  } catch (e) {}
  try {
    if (W.StreamAppChannel && typeof W.StreamAppChannel.postMessage === 'function') {
      W.StreamAppChannel.postMessage(json);
      return;
    }
  } catch (e) {}
  try {
    if (W.top && W.top !== W && W.top.StreamAppChannel && typeof W.top.StreamAppChannel.postMessage === 'function') {
      W.top.StreamAppChannel.postMessage(json);
    }
  } catch (e) {}
}

function forwardToFrames(cmd) {
  try {
    var frames = D.querySelectorAll('iframe');
    for (var i = 0; i < frames.length; i++) {
      try {
        if (frames[i].contentWindow) {
          frames[i].contentWindow.postMessage({ __saCmd: 1, cmd: cmd }, '*');
        }
      } catch (e) {}
    }
  } catch (e) {}
}

function css(el, obj) {
  for (var k in obj) {
    try { el.style.setProperty(k, obj[k], 'important'); } catch (e) {}
  }
}

// ---------------------------------------------------------------- parent iframe maximize
function fillElement(el, isVideo) {
  var saved = { el: el, style: el.getAttribute('style') };
  css(el, {
    position: 'fixed',
    inset: '0',
    top: '0',
    left: '0',
    right: '0',
    bottom: '0',
    width: '100vw',
    height: '100vh',
    'max-width': 'none',
    'max-height': 'none',
    'min-width': '0',
    'min-height': '0',
    margin: '0',
    padding: '0',
    border: '0',
    'border-radius': '0',
    'clip-path': 'none',
    transform: 'none',
    background: '#000',
    display: 'block',
    visibility: 'visible',
    opacity: '1',
    'z-index': '2147483640'
  });
  if (isVideo) css(el, { 'object-fit': fitMode });
  return saved;
}

function unfillElement(saved) {
  if (!saved || !saved.el) return;
  try {
    if (saved.style == null) saved.el.removeAttribute('style');
    else saved.el.setAttribute('style', saved.style);
  } catch (e) {}
}

function askParent(kind) {
  try {
    if (W.parent && W.parent !== W) {
      W.parent.postMessage({ __saFrame: kind }, '*');
    }
  } catch (e) {}
}

// ---------------------------------------------------------------- player detection (hls.js / video.js / jwplayer)
var hlsSeen = [];
try {
  Object.defineProperty(Object.prototype, 'levelController', {
    configurable: true,
    enumerable: false,
    get: function () { return undefined; },
    set: function (x) {
      try {
        Object.defineProperty(this, 'levelController', {
          value: x, writable: true, configurable: true, enumerable: true
        });
        if (typeof this.loadSource === 'function' && typeof WeakRef !== 'undefined') {
          hlsSeen.push(new WeakRef(this));
        }
      } catch (e) {}
    }
  });
} catch (e) {}

function getHls() {
  for (var i = hlsSeen.length - 1; i >= 0; i--) {
    var x = hlsSeen[i].deref();
    if (x && x.media === V && x.levels) return x;
  }
  return null;
}

function getVideoJs() {
  try {
    if (W.videojs && typeof W.videojs.getAllPlayers === 'function') {
      var list = W.videojs.getAllPlayers();
      for (var i = 0; i < list.length; i++) {
        var el = list[i].el && list[i].el();
        if (el && (el === V || el.contains(V))) return list[i];
      }
    }
  } catch (e) {}
  return null;
}

function getJw() {
  try {
    if (typeof W.jwplayer === 'function') {
      var j = W.jwplayer();
      if (j && typeof j.getQualityLevels === 'function') return j;
    }
  } catch (e) {}
  return null;
}

var qualityPickers = {};
function readQualities() {
  qualityPickers = {};
  if (!V) return [];
  var out = [];
  try {
    var x = getHls();
    if (x && x.levels && x.levels.length > 1) {
      var auto = !!x.autoLevelEnabled;
      qualityPickers['__auto__'] = function () { x.nextLevel = -1; x.currentLevel = -1; };
      for (var i = 0; i < x.levels.length; i++) {
        var q = x.levels[i];
        var id = 'hls:' + i;
        (function (idx) {
          qualityPickers[id] = function () { x.nextLevel = idx; };
        })(i);
        out.push({
          id: id,
          height: q.height || 0,
          bitrate: q.bitrate || 0,
          selected: !auto && x.currentLevel === i
        });
      }
      return out;
    }
    var j = getJw();
    if (j) {
      var jq = j.getQualityLevels();
      if (jq && jq.length > 1) {
        var ci = j.getCurrentQuality();
        qualityPickers['__auto__'] = function () { j.setCurrentQuality(0); };
        for (var k = 0; k < jq.length; k++) {
          var item = jq[k];
          var lbl = String(item.label || '');
          if (/^auto$/i.test(lbl)) {
            (function (idx) { qualityPickers['__auto__'] = function () { j.setCurrentQuality(idx); }; })(k);
            continue;
          }
          var jid = 'jw:' + k;
          (function (idx) { qualityPickers[jid] = function () { j.setCurrentQuality(idx); }; })(k);
          var m = lbl.match(/(\d{3,4})/);
          out.push({
            id: jid,
            height: item.height || (m ? parseInt(m[1], 10) : 0),
            bitrate: item.bitrate || 0,
            selected: k === ci
          });
        }
        return out;
      }
    }
    var vp = getVideoJs();
    if (vp && typeof vp.qualityLevels === 'function') {
      var ql = vp.qualityLevels();
      if (ql && ql.length > 1) {
        qualityPickers['__auto__'] = function () {
          for (var a = 0; a < ql.length; a++) ql[a].enabled = true;
        };
        var enabledCount = 0;
        for (var b = 0; b < ql.length; b++) if (ql[b].enabled) enabledCount++;
        for (var c = 0; c < ql.length; c++) {
          var z = ql[c];
          var vid = 'vjs:' + c;
          (function (idx) {
            qualityPickers[vid] = function () {
              for (var n = 0; n < ql.length; n++) ql[n].enabled = (n === idx);
            };
          })(c);
          out.push({
            id: vid,
            height: z.height || 0,
            bitrate: z.bitrate || 0,
            selected: enabledCount === 1 && !!z.enabled
          });
        }
        return out;
      }
    }
    var sources = [].filter.call(V.querySelectorAll('source'), function (s) {
      return s.src && (s.getAttribute('label') || s.getAttribute('size') || s.getAttribute('res') || s.getAttribute('title'));
    });
    if (sources.length > 1) {
      for (var sIdx = 0; sIdx < sources.length; sIdx++) {
        var el = sources[sIdx];
        var rawLbl = el.getAttribute('label') || el.getAttribute('size') || el.getAttribute('res') || el.getAttribute('title') || '';
        var hm = rawLbl.match(/(\d{3,4})/);
        var sid = 'src:' + sIdx;
        (function (srcUrl) {
          qualityPickers[sid] = function () {
            if (!V) return;
            var t = V.currentTime, was = !V.paused, r = V.playbackRate;
            V.src = srcUrl;
            V.addEventListener('loadedmetadata', function f() {
              V.removeEventListener('loadedmetadata', f);
              V.currentTime = t;
              V.playbackRate = r;
              if (was) V.play().catch(function () {});
            });
          };
        })(el.src);
        out.push({
          id: sid,
          height: hm ? parseInt(hm[1], 10) : 0,
          bitrate: 0,
          selected: V.currentSrc === el.src
        });
      }
    }
  } catch (e) {}
  return out;
}

var audioPickers = {};
function readAudioTracks() {
  audioPickers = {};
  if (!V) return [];
  var out = [];
  try {
    var x = getHls();
    if (x && x.audioTracks && x.audioTracks.length > 1) {
      for (var i = 0; i < x.audioTracks.length; i++) {
        var t = x.audioTracks[i];
        var id = 'hls:' + i;
        (function (idx) { audioPickers[id] = function () { x.audioTrack = idx; }; })(i);
        out.push({
          id: id,
          label: t.name || t.lang || ('Audio ' + (i + 1)),
          selected: x.audioTrack === i
        });
      }
      return out;
    }
    var j = getJw();
    if (j && typeof j.getAudioTracks === 'function') {
      var ja = j.getAudioTracks();
      if (ja && ja.length > 1) {
        var cur = typeof j.getCurrentAudioTrack === 'function' ? j.getCurrentAudioTrack() : 0;
        for (var k = 0; k < ja.length; k++) {
          var jid = 'jw:' + k;
          (function (idx) { audioPickers[jid] = function () { j.setCurrentAudioTrack(idx); }; })(k);
          out.push({
            id: jid,
            label: ja[k].name || ja[k].language || ('Audio ' + (k + 1)),
            selected: k === cur
          });
        }
        return out;
      }
    }
  } catch (e) {}
  return out;
}

var subPickers = {};
function readSubtitleTracks() {
  subPickers = {};
  if (!V) return [];
  var out = [];
  try {
    var x = getHls();
    if (x && x.subtitleTracks && x.subtitleTracks.length > 0) {
      for (var i = 0; i < x.subtitleTracks.length; i++) {
        var t = x.subtitleTracks[i];
        var id = 'hls:' + i;
        (function (idx, tid) {
          subPickers[tid] = function () {
            suppressPageSubs = false;
            selectedPageSubId = tid;
            x.subtitleTrack = idx;
            x.subtitleDisplay = true;
          };
        })(i, id);
        out.push({
          id: id,
          label: t.name || t.lang || ('Subtitle ' + (i + 1)),
          language: t.lang || '',
          selected: !suppressPageSubs && x.subtitleTrack === i && !!x.subtitleDisplay
        });
      }
      return out;
    }
    var j = getJw();
    if (j && typeof j.getCaptionsList === 'function') {
      var jc = j.getCaptionsList();
      if (jc && jc.length > 1) {
        var curC = typeof j.getCurrentCaptions === 'function' ? j.getCurrentCaptions() : 0;
        for (var k = 0; k < jc.length; k++) {
          var lbl = jc[k].label || '';
          if (/^off$/i.test(lbl)) continue;
          var jid = 'jw:' + k;
          (function (idx, tid) {
            subPickers[tid] = function () {
              suppressPageSubs = false;
              selectedPageSubId = tid;
              j.setCurrentCaptions(idx);
            };
          })(k, jid);
          out.push({
            id: jid,
            label: lbl || ('Subtitle ' + k),
            language: jc[k].language || '',
            selected: !suppressPageSubs && curC === k
          });
        }
        return out;
      }
    }
    if (V.textTracks && V.textTracks.length > 0) {
      for (var m = 0; m < V.textTracks.length; m++) {
        var tt = V.textTracks[m];
        if (tt.kind !== 'subtitles' && tt.kind !== 'captions') continue;
        var tid = 'tt:' + m;
        (function (track, idKey) {
          subPickers[idKey] = function () {
            suppressPageSubs = false;
            selectedPageSubId = idKey;
            for (var n = 0; n < V.textTracks.length; n++) {
              if (V.textTracks[n] !== track && V.textTracks[n].mode === 'showing') {
                V.textTracks[n].mode = 'disabled';
              }
            }
            track.mode = 'showing';
          };
        })(tt, tid);
        out.push({
          id: tid,
          label: tt.label || tt.language || ('Subtitle ' + (m + 1)),
          language: tt.language || '',
          selected: !suppressPageSubs && tt.mode === 'showing'
        });
      }
    }
  } catch (e) {}
  return out;
}

function disablePageSubtitles() {
  suppressPageSubs = true;
  selectedPageSubId = null;
  if (!V) return;
  try {
    var x = getHls();
    if (x) { x.subtitleDisplay = false; x.subtitleTrack = -1; }
  } catch (e) {}
  try {
    var j = getJw();
    if (j && typeof j.setCurrentCaptions === 'function') j.setCurrentCaptions(0);
  } catch (e) {}
  try {
    if (V.textTracks) {
      for (var i = 0; i < V.textTracks.length; i++) {
        if (V.textTracks[i].mode === 'showing') V.textTracks[i].mode = 'disabled';
      }
    }
  } catch (e) {}
}

// ---------------------------------------------------------------- reference cues for auto-sync
var refProbeTimer = 0;
function tryExtractReferenceCues() {
  if (!V) return;
  var src = V.currentSrc || V.src || 'inline';
  if (refSentSrc === src) return;
  if (!V.textTracks || V.textTracks.length === 0) return;

  var candidate = null;
  for (var i = 0; i < V.textTracks.length; i++) {
    var t = V.textTracks[i];
    if (t.kind !== 'subtitles' && t.kind !== 'captions') continue;
    if (t.cues && t.cues.length >= 20) { candidate = t; break; }
    if (!candidate) candidate = t;
    if (/^en/i.test(t.language || '') || /english/i.test(t.label || '')) candidate = t;
  }
  if (!candidate) return;

  function emitFrom(track) {
    if (!track || !track.cues || track.cues.length < 20) return false;
    var cues = [];
    var limit = Math.min(track.cues.length, 2500);
    for (var k = 0; k < limit; k++) {
      var c = track.cues[k];
      if (isFinite(c.startTime) && isFinite(c.endTime) && c.endTime > c.startTime) {
        cues.push([Math.round(c.startTime * 1000), Math.round(c.endTime * 1000)]);
      }
    }
    if (cues.length < 20) return false;
    refSentSrc = src;
    send({ type: 'referenceCues', cues: cues });
    return true;
  }

  if (emitFrom(candidate)) return;

  // Load cues silently in hidden mode without showing them on screen.
  var prevMode = candidate.mode;
  if (prevMode === 'disabled') {
    try { candidate.mode = 'hidden'; } catch (e) { return; }
  }
  var tries = 0;
  stopT(refProbeTimer);
  function poll() {
    if (!V || refSentSrc === src) return;
    if (emitFrom(candidate)) {
      if (prevMode === 'disabled' && suppressPageSubs) {
        try { candidate.mode = 'disabled'; } catch (e) {}
      }
      return;
    }
    if (++tries < 15) refProbeTimer = later(poll, 800);
  }
  refProbeTimer = later(poll, 600);
}

// ---------------------------------------------------------------- hide site controls over video
function up(n) { return n.parentElement || (n.getRootNode && n.getRootNode().host) || null; }

function boxOf(v) {
  var p = v, r = v.getBoundingClientRect();
  for (;;) {
    var q = up(p);
    if (!q || q === D.body || q === D.documentElement) break;
    var b = q.getBoundingClientRect();
    while (b.height < 2 && b.width && up(q) && up(q) !== D.body && up(q) !== D.documentElement) {
      q = up(q); b = q.getBoundingClientRect();
    }
    var tall = b.height >= r.height * 0.7 && b.height <= r.height + 90;
    var wide = Math.abs(b.width - r.width) <= 12 || (b.width >= r.width * 0.7 && b.width < r.width);
    if (!tall || !wide || q.querySelectorAll('video').length > 1) break;
    p = q;
  }
  return p;
}

function hideOne(c) {
  if (!c || c === V || (c.__saHid && c.style && c.style.opacity === '0') ||
      c.tagName === 'SCRIPT' || c.tagName === 'STYLE' || c.tagName === 'VIDEO' ||
      !c.style || c.contains(V)) return;
  if (/caption|subtitle|text-?track|\bcue/i.test((typeof c.className === 'string' ? c.className + ' ' : '') + (c.id || ''))) return;
  if (!c.__saHid) {
    c.__saHid = 1;
    hid.push([
      c,
      c.style.getPropertyValue('opacity'),
      c.style.getPropertyPriority('opacity'),
      c.style.getPropertyValue('pointer-events'),
      c.style.getPropertyPriority('pointer-events')
    ]);
  }
  c.style.setProperty('opacity', '0', 'important');
  c.style.setProperty('pointer-events', 'none', 'important');
}

function hideSite() {
  if (!V || !box) return;
  for (var n = V; n && n !== box; n = up(n)) {
    var p = up(n);
    if (!p) break;
    if (n.parentNode) {
      [].forEach.call(n.parentNode.children, function (c) { if (c !== n) hideOne(c); });
    }
  }
}

function unhide() {
  for (var i = 0; i < hid.length; i++) {
    var x = hid[i];
    x[0].__saHid = 0;
    if (x[1]) x[0].style.setProperty('opacity', x[1], x[2]);
    else x[0].style.removeProperty('opacity');
    if (x[3]) x[0].style.setProperty('pointer-events', x[3], x[4]);
    else x[0].style.removeProperty('pointer-events');
  }
  hid = [];
}

function hideEngine(v) {
  try {
    if (!bareSheet && typeof CSSStyleSheet !== 'undefined') {
      bareSheet = new CSSStyleSheet();
      bareSheet.replaceSync('video[data-sa-player]::-webkit-media-controls{display:none!important}');
    }
    var root = v.getRootNode();
    if (bareSheet && root && root.adoptedStyleSheets && root.adoptedStyleSheets.indexOf(bareSheet) < 0) {
      root.adoptedStyleSheets = [].concat([].slice.call(root.adoptedStyleSheets), bareSheet);
    }
    v.setAttribute('data-sa-player', '');
  } catch (e) {}
}

// ---------------------------------------------------------------- adopt / release
function usable(v) {
  if (!v || !v.isConnected || v.__saNo) return false;
  if (v.srcObject && W.MediaStream && v.srcObject instanceof MediaStream) return false;
  var hasSrc = !!(v.currentSrc || v.src || v.querySelector('source') || v.readyState >= 1);
  if (!hasSrc) return false;
  if (v.readyState < 1 && v.networkState === 3) return false;
  if (v.muted && v.loop) return false;
  if (v.muted && isFinite(v.duration) && v.duration > 0 && v.duration < 8) return false;
  var r = v.getBoundingClientRect();
  var bigEnough = r.width >= 120 && r.height >= 70;
  var active = !v.paused || v.currentTime > 0 || (v.readyState >= 1 && isFinite(v.duration) && v.duration >= 15);
  return active && (bigEnough || !v.paused);
}

function pickVideo() {
  var best = null, score = -1;
  live.forEach(function (v) {
    if (!v.isConnected) { live.delete(v); return; }
    if (!usable(v)) return;
    var r = v.getBoundingClientRect();
    var s = r.width * r.height + (!v.paused ? 1e8 : 0) + (v === V ? 5e6 : 0) + (isFinite(v.duration) && v.duration > 60 ? 2e7 : 0);
    if (s > score) { score = s; best = v; }
  });
  return best;
}

function applyStartSeek(v) {
  if (hasSeekedStart || startAtSec <= 0) return;
  if (v.readyState >= 1 && isFinite(v.duration) && v.duration > startAtSec + 2) {
    if (Math.abs(v.currentTime - startAtSec) > 2) {
      try { v.currentTime = startAtSec; } catch (e) {}
    }
    hasSeekedStart = true;
  }
}

function adopt(v) {
  V = v;
  live.add(v);
  box = boxOf(v);
  applyStartSeek(v);

  if (appEnabled) {
    attrs = { controls: v.hasAttribute('controls') };
    v.removeAttribute('controls');
    hideEngine(v);
    ctl = new MutationObserver(function () {
      if (V && appEnabled && V.hasAttribute('controls')) {
        attrs.controls = true;
        V.removeAttribute('controls');
      }
    });
    ctl.observe(v, { attributes: true, attributeFilter: ['controls'] });
    hideSite();
    filled = fillElement(v, true);
    askParent('fill');
  }

  if (suppressPageSubs) disablePageSubtitles();
  tryExtractReferenceCues();
  publishState(true);
}

function release(notify) {
  var v = V;
  if (!v) return;
  stopT(refProbeTimer);
  if (ctl) { ctl.disconnect(); ctl = null; }
  unfillElement(filled);
  filled = null;
  askParent('unfill');
  unhide();
  if (attrs && attrs.controls) {
    try { v.setAttribute('controls', ''); } catch (e) {}
  }
  v.removeAttribute('data-sa-player');
  V = null;
  box = null;
  attrs = null;
  if (notify) send({ type: 'detached' });
}

function enterAppPresentation() {
  if (!V || filled) return;
  attrs = { controls: V.hasAttribute('controls') };
  V.removeAttribute('controls');
  hideEngine(V);
  if (!ctl) {
    ctl = new MutationObserver(function () {
      if (V && appEnabled && V.hasAttribute('controls')) {
        attrs.controls = true;
        V.removeAttribute('controls');
      }
    });
    ctl.observe(V, { attributes: true, attributeFilter: ['controls'] });
  }
  box = boxOf(V);
  hideSite();
  filled = fillElement(V, true);
  askParent('fill');
}

function exitAppPresentation() {
  if (ctl) { ctl.disconnect(); ctl = null; }
  unfillElement(filled);
  filled = null;
  askParent('unfill');
  unhide();
  if (V) {
    if (attrs && attrs.controls) {
      try { V.setAttribute('controls', ''); } catch (e) {}
    }
    V.removeAttribute('data-sa-player');
  }
}

// ---------------------------------------------------------------- state publishing
function bufferedEnd(v) {
  var b = v.buffered, end = 0;
  if (!b) return 0;
  for (var i = 0; i < b.length; i++) {
    if (b.start(i) <= v.currentTime + 1) end = Math.max(end, b.end(i));
  }
  return end;
}

function publishState(immediate) {
  if (!V || !V.isConnected) return;
  var now = Date.now();
  if (!immediate && now - lastStateAt < 220) return;
  lastStateAt = now;

  var q = readQualities();
  var a = readAudioTracks();
  var s = readSubtitleTracks();
  var sig = JSON.stringify([q, a, s]);
  var tracksChanged = sig !== lastTracksSig;
  if (tracksChanged) lastTracksSig = sig;

  var dur = isFinite(V.duration) && V.duration > 0 ? V.duration : 0;
  var msg = {
    type: 'state',
    attached: true,
    appEnabled: appEnabled,
    playing: !V.paused && !V.ended,
    buffering: !V.paused && (V.readyState < 3 || V.seeking),
    currentTime: isFinite(V.currentTime) ? V.currentTime : 0,
    duration: dur,
    buffered: bufferedEnd(V),
    rate: V.playbackRate || 1,
    width: V.videoWidth || 0,
    height: V.videoHeight || 0,
    muted: !!V.muted
  };
  if (tracksChanged || immediate) {
    msg.qualities = q;
    msg.audioTracks = a;
    msg.subtitleTracks = s;
  }
  send(msg);
}

// ---------------------------------------------------------------- commands from Flutter
function handleCommand(cmd) {
  if (!cmd || typeof cmd !== 'object') return;
  if (cmd.action === 'useSitePlayer') {
    appEnabled = false;
    exitAppPresentation();
    forwardToFrames(cmd);
    publishState(true);
    return;
  }
  if (cmd.action === 'useAppPlayer') {
    appEnabled = true;
    if (V) enterAppPresentation();
    else scan();
    forwardToFrames(cmd);
    publishState(true);
    return;
  }
  if (cmd.action === 'disableSubtitles') {
    disablePageSubtitles();
    forwardToFrames(cmd);
    publishState(true);
    return;
  }
  if (cmd.action === 'setFit') {
    fitMode = cmd.fit === 'cover' ? 'cover' : 'contain';
    if (V && filled) css(V, { 'object-fit': fitMode });
    forwardToFrames(cmd);
    return;
  }
  if (!V) {
    forwardToFrames(cmd);
    return;
  }
  switch (cmd.action) {
    case 'play':
      var p = V.play();
      if (p && p.catch) {
        p.catch(function (e) {
          if (e && e.name !== 'AbortError' && V && V.readyState === 0) {
            V.__saNo = 1;
            release(true);
          }
        });
      }
      break;
    case 'pause':
      V.pause();
      break;
    case 'seek':
      var t = Number(cmd.seconds);
      if (isFinite(t)) {
        var max = isFinite(V.duration) && V.duration > 0 ? Math.max(0, V.duration - 0.25) : t;
        V.currentTime = Math.max(0, Math.min(max, t));
        publishState(true);
      }
      break;
    case 'setRate':
      var r = Number(cmd.rate);
      if (isFinite(r) && r > 0) {
        V.playbackRate = r;
        publishState(true);
      }
      break;
    case 'selectQuality':
      var qFn = cmd.id == null ? qualityPickers['__auto__'] : qualityPickers[cmd.id];
      if (typeof qFn === 'function') {
        try { qFn(); } catch (e) {}
        later(function () { publishState(true); }, 200);
      }
      break;
    case 'selectAudio':
      var aFn = audioPickers[cmd.id];
      if (typeof aFn === 'function') {
        try { aFn(); } catch (e) {}
        later(function () { publishState(true); }, 200);
      }
      break;
    case 'selectSubtitle':
      if (cmd.id == null) {
        disablePageSubtitles();
      } else {
        var sFn = subPickers[cmd.id];
        if (typeof sFn === 'function') {
          try { sFn(); } catch (e) {}
        }
      }
      later(function () { publishState(true); }, 150);
      break;
    case 'refreshTracks':
      lastTracksSig = '';
      tryExtractReferenceCues();
      publishState(true);
      break;
  }
}

// Listen on WebMessageListener (Android multi-frame)
try {
  if (W.__streamAppPlayer) {
    W.__streamAppPlayer.onmessage = function (ev) {
      try {
        var parsed = typeof ev.data === 'string' ? JSON.parse(ev.data) : ev.data;
        handleCommand(parsed);
      } catch (e) {}
    };
  }
} catch (e) {}

// Global hook for Windows / fallback executeScript
W.__streamAppHandleCommand = function (cmd) {
  try {
    handleCommand(typeof cmd === 'string' ? JSON.parse(cmd) : cmd);
  } catch (e) {}
};

// Cross-frame postMessage relay (commands down, iframe fill/unfill up)
on(W, 'message', function (e) {
  var d = e.data;
  if (!d || typeof d !== 'object') return;
  if (d.__saCmd) {
    handleCommand(d.cmd);
    return;
  }
  if (d.__saFrame === 'fill' || d.__saFrame === 'unfill') {
    var frames = D.querySelectorAll('iframe');
    var srcFrame = null;
    for (var i = 0; i < frames.length; i++) {
      if (frames[i].contentWindow === e.source) { srcFrame = frames[i]; break; }
    }
    if (!srcFrame) return;
    if (d.__saFrame === 'fill') {
      if (filledFrame && filledFrame.el !== srcFrame) unfillElement(filledFrame);
      if (!filledFrame) filledFrame = fillElement(srcFrame, false);
      askParent('fill');
    } else {
      if (filledFrame) { unfillElement(filledFrame); filledFrame = null; }
      askParent('unfill');
    }
  }
}, true);

// ---------------------------------------------------------------- video discovery loop
var mediaEvents = [
  'play', 'playing', 'pause', 'waiting', 'canplay', 'loadedmetadata',
  'timeupdate', 'progress', 'durationchange', 'seeked', 'ended',
  'resize', 'volumechange', 'ratechange', 'emptied', 'error'
];

function watch(root) {
  if (!root || roots.has(root)) return;
  roots.add(root);
  for (var i = 0; i < mediaEvents.length; i++) {
    on(root, mediaEvents[i], onMediaEvent, true);
  }
}

var looking = false;
function look() {
  if (looking) return;
  looking = true;
  raf(function () {
    looking = false;
    var best = pickVideo();
    if (best !== V) {
      if (V) release(!best);
      if (best) adopt(best);
    }
  });
}

function onMediaEvent(e) {
  var v = e.target;
  if (!v || v.tagName !== 'VIDEO') return;
  live.add(v);
  if (v === V) {
    applyStartSeek(v);
    if (suppressPageSubs && (e.type === 'loadedmetadata' || e.type === 'play' || e.type === 'playing')) {
      disablePageSubtitles();
    }
    if (e.type === 'loadedmetadata' || e.type === 'playing') {
      tryExtractReferenceCues();
    }
    var imm = e.type !== 'timeupdate' && e.type !== 'progress';
    publishState(imm);
  } else if (e.type === 'play' || e.type === 'playing' || e.type === 'loadedmetadata' || e.type === 'durationchange') {
    look();
    later(look, 400);
  }
}

function scan() {
  try {
    var vids = D.querySelectorAll('video');
    for (var i = 0; i < vids.length; i++) live.add(vids[i]);
  } catch (e) {}
  if (V && !V.isConnected) release(true);
  if (V && appEnabled && filled) hideSite();
  if (V) {
    tryExtractReferenceCues();
    publishState(false);
  }
  look();
}

watch(W);
try {
  Element.prototype.attachShadow = new Proxy(Element.prototype.attachShadow, {
    apply: function (f, self, a) {
      var r = Reflect.apply(f, self, a);
      watch(r);
      return r;
    }
  });
} catch (e) {}

on(D, 'DOMContentLoaded', scan, true);
on(W, 'load', scan, true);
every(scan, 1000);
})();
