import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'l10n.dart';

/// True when [url] is a plain video file (or our own storage), which the
/// native video player handles. Everything else is shown in the in-app web
/// player (YouTube, Vimeo, Zoom/Meet/Teams pages, Facebook, Twitch...).
bool isDirectVideoUrl(String url) {
  final u = url.toLowerCase();
  if (u.contains('/storage/v1/')) return true;
  final path = Uri.tryParse(u)?.path ?? u;
  return ['.mp4', '.m4v', '.webm', '.mov', '.mkv', '.m3u8']
      .any((e) => path.endsWith(e));
}

String? _youtubeId(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return null;
  final host = uri.host.toLowerCase();
  if (host.contains('youtu.be')) {
    return uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
  }
  if (host.contains('youtube.com')) {
    final v = uri.queryParameters['v'];
    if (v != null && v.isNotEmpty) return v;
    final seg = uri.pathSegments;
    for (final key in ['live', 'embed', 'shorts']) {
      final i = seg.indexOf(key);
      if (i >= 0 && i + 1 < seg.length) return seg[i + 1];
    }
  }
  return null;
}

String? _vimeoId(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.host.toLowerCase().contains('vimeo.com')) {
    return null;
  }
  for (final p in uri.pathSegments) {
    if (RegExp(r'^\d+$').hasMatch(p)) return p;
  }
  return null;
}

String _iframePage(String src) => '<html><head><meta name="viewport" '
    'content="width=device-width, initial-scale=1"></head>'
    '<body style="margin:0;background:#000">'
    '<iframe src="$src" frameborder="0" allowfullscreen '
    'allow="autoplay; encrypted-media; fullscreen; picture-in-picture" '
    'style="position:absolute;top:0;left:0;width:100%;height:100%"></iframe>'
    '</body></html>';

/// Plays a page or stream inside the app (no external browser).
/// Injected into the m.youtube.com page when embedding is blocked: reports the
/// real <video> position and shows only the player area (everything else hidden).
const _kFallbackJs = r'''
(function(){
  if(window.__dk){return;} window.__dk=1;
  var st=document.createElement('style');
  st.textContent='html,body{background:#000!important;overflow:hidden!important;margin:0!important}'+
    '.dk-hide{display:none!important}.dk-fill{position:fixed!important;left:0!important;top:0!important;'+
    'width:100vw!important;height:100vh!important;max-height:none!important;margin:0!important;padding:0!important;z-index:2147483647!important;background:#000!important}';
  (document.head||document.documentElement).appendChild(st);
  function isolate(){
    try{
      var v=document.querySelector('video');
      if(!v){return;}
      var root=v.closest('.html5-video-player')||v.closest('#player')||v.parentElement;
      if(!root){return;}
      root.classList.add('dk-fill');
      var n=root;
      while(n&&n!==document.body){
        var par=n.parentElement;
        if(!par){break;}
        for(var i=0;i<par.children.length;i++){
          var c=par.children[i];
          if(c!==n&&c.tagName!=='SCRIPT'&&c.tagName!=='STYLE'){c.classList.add('dk-hide');}
        }
        n=par;
      }
    }catch(e){}
  }
  isolate();
  try{new MutationObserver(isolate).observe(document.documentElement,{childList:true,subtree:true});}catch(e){}
  setInterval(function(){
    try{
      var v=document.querySelector('video');
      if(!v||!v.duration||!isFinite(v.duration)){return;}
      var d=Math.floor(v.duration);
      if(v.ended){Flutter.postMessage('t:'+(d-1)+':'+d);return;}
      if(!v.paused){Flutter.postMessage('t:'+Math.floor(v.currentTime)+':'+d);}
    }catch(e){}
  },1000);
  // Nothing playable on this page either (the owner blocked it everywhere):
  // tell the app, which then shows one plain sentence, not YouTube's code.
  function dkNoVideo(){
    try{
      if(document.querySelector('video')){return;}
      Flutter.postMessage('novid');
    }catch(e){}
  }
  setTimeout(dkNoVideo,10000);
  setTimeout(dkNoVideo,20000);
})();
''';

class InAppWebPlayer extends StatefulWidget {
  const InAppWebPlayer(
      {super.key,
      required this.url,
      this.startAt = 0,
      this.onTick,
      this.onNoTracking});

  final String url;

  /// Second to start from: a lesson the student already watched continues
  /// where they stopped instead of from the beginning.
  final int startAt;

  /// Called about once a second while the video really plays:
  /// (current second, total seconds).
  final void Function(int position, int duration)? onTick;

  /// Called when the player cannot report real play time (other sites, or
  /// YouTube embedding blocked), so the caller falls back to a timer.
  final VoidCallback? onNoTracking;

  @override
  State<InAppWebPlayer> createState() => _InAppWebPlayerState();
}

class _InAppWebPlayerState extends State<InAppWebPlayer> {
  late final WebViewController _c;
  bool _loading = true;
  bool _failed = false;
  bool _blocked = false;
  bool _dead = false;
  bool _ready = false;
  bool _gotTick = false;
  String? get _yid => _youtubeId(widget.url);

  String _ytPage(String id) => '<html><head><meta name="viewport" '
      'content="width=device-width, initial-scale=1"></head>'
      '<body style="margin:0;background:#000"><div id="p" '
      'style="position:absolute;top:0;left:0;width:100%;height:100%"></div>'
      '<link rel="preconnect" href="https://www.youtube.com">'
      '<link rel="preconnect" href="https://i.ytimg.com">'
      '<script src="https://www.youtube.com/iframe_api"></script><script>'
      'var pl;function onYouTubeIframeAPIReady(){pl=new YT.Player("p",{'
      'videoId:"$id",width:"100%",height:"100%",'
      'playerVars:{playsinline:1,rel:0,autoplay:1,start:${widget.startAt},'
      'origin:"https://eduspace.app"},'
      'events:{onReady:function(e){Flutter.postMessage("rdy");try{e.target.playVideo()}catch(x){}},'
      'onStateChange:function(e){if(e.data==0){try{var d=Math.floor(pl.getDuration());'
      'Flutter.postMessage("t:"+(d-1)+":"+d)}catch(x){}}},'
      'onError:function(e){Flutter.postMessage("err:"+e.data)}}})}'
      'setInterval(function(){try{if(pl&&pl.getPlayerState()==1){'
      'Flutter.postMessage("t:"+Math.floor(pl.getCurrentTime())+":"+'
      'Math.floor(pl.getDuration()))}}catch(e){}},1000);'
      '</script></body></html>';

  void _onMsg(String m) {
    if (m == 'rdy') {
      if (mounted && !_ready) setState(() => _ready = true);
    } else if (m.startsWith('t:')) {
      final p = m.split(':');
      final pos = int.tryParse(p[1]) ?? 0;
      final dur = int.tryParse(p[2]) ?? 0;
      _gotTick = true;
      widget.onTick?.call(pos, dur);
    } else if (m == 'novid') {
      // The fallback page has no video either: the video is not playable in
      // the app at all. Show our own sentence and do not count watch time.
      if (mounted && !_dead) {
        setState(() {
          _dead = true;
          _blocked = false;
          _loading = false;
        });
      }
    } else if (m.startsWith('err:')) {
      // Embedding disabled by the owner (101/150/152/153) or any player
      // error: open the YouTube page itself, still inside the app.
      final id = _youtubeId(widget.url);
      if (id != null && mounted) {
        setState(() {
          _blocked = true;
          _loading = true;
        });
        _c.loadRequest(Uri.parse('https://m.youtube.com/watch?v=$id'
            '${widget.startAt > 0 ? '&t=${widget.startAt}s' : ''}'));
        // The YouTube page has its own <video>: read its real position (injected
        // on page load). Only if nothing reports within 12 s use the timer.
        _gotTick = false;
        Future.delayed(const Duration(seconds: 12), () {
          if (mounted && !_gotTick && !_dead) widget.onNoTracking?.call();
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _c = WebViewController()
      ..addJavaScriptChannel('Flutter', onMessageReceived: (m) => _onMsg(m.message))
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(NavigationDelegate(
        onPageFinished: (_) {
          if (_blocked) _c.runJavaScript(_kFallbackJs);
          if (mounted) setState(() => _loading = false);
        },
        onWebResourceError: (e) {
          if (e.isForMainFrame == true && mounted) {
            setState(() {
              _failed = true;
              _loading = false;
            });
          }
        },
      ));
    final yt = _youtubeId(widget.url);
    final vm = _vimeoId(widget.url);
    // Do not leave the spinner over the player: the player shows its own loading state.
    Future.delayed(const Duration(seconds: 8), () {
      if (mounted && !_ready) setState(() => _ready = true);
    });
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted && _loading) setState(() => _loading = false);
    });
    if (yt != null) {
      _c.loadHtmlString(_ytPage(yt), baseUrl: 'https://eduspace.app');
    } else if (vm != null) {
      _c.loadHtmlString(
        _iframePage('https://player.vimeo.com/video/$vm?autoplay=1'),
        baseUrl: 'https://player.vimeo.com',
      );
    } else if (isDirectVideoUrl(widget.url)) {
      _c.loadHtmlString(
        '<html><head><meta name="viewport" content="width=device-width, initial-scale=1"></head>'
        '<body style="margin:0;background:#000"><video controls autoplay playsinline '
        'style="width:100%;height:100%" src="${widget.url}"></video></body></html>',
        baseUrl: 'https://eduspace.app',
      );
    } else {
      _c.loadRequest(Uri.parse(widget.url));
    }
    if (yt == null) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => widget.onNoTracking?.call());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        WebViewWidget(controller: _c),
        if (_yid != null && !_ready && !_blocked && !_failed)
          Positioned.fill(
            child: IgnorePointer(
              child: Stack(fit: StackFit.expand, children: [
                Image.network('https://i.ytimg.com/vi/$_yid/hqdefault.jpg',
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.black)),
                const Center(child: CircularProgressIndicator()),
              ]),
            ),
          ),
        if (_loading && _yid == null) const Center(child: CircularProgressIndicator()),
        if (_blocked)
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: Container(
              color: Colors.black54,
              padding: const EdgeInsets.all(6),
              child: Row(children: [
                Expanded(
                  child: Text(S.of(context).t('video_embed_blocked'),
                      style: const TextStyle(color: Colors.white, fontSize: 11)),
                ),
              ]),
            ),
          ),
        if (_dead)
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline,
                          color: Colors.white70, size: 40),
                      const SizedBox(height: 10),
                      Text(S.of(context).t('video_cannot_play'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 14)),
                      const SizedBox(height: 16),
                      // The spec is explicit: nothing opens outside the app, and
                      // there is no "watch on YouTube" button. A dead video gets
                      // a retry inside the player instead of a way out of it.
                      FilledButton.icon(
                        onPressed: () {
                          setState(() {
                            _dead = false;
                            _loading = true;
                          });
                          _c.reload();
                        },
                        icon: const Icon(Icons.refresh),
                        label: Text(S.of(context).t('retry')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (_failed)
          Container(
            color: Colors.black87,
            alignment: Alignment.center,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, color: Colors.white, size: 40),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: () {
                    setState(() {
                      _failed = false;
                      _loading = true;
                    });
                    _c.reload();
                  },
                  icon: const Icon(Icons.refresh),
                  label: Text(S.of(context).t('retry')),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Full-screen in-app player for live sessions and recordings.
class InAppPlayerScreen extends StatelessWidget {
  const InAppPlayerScreen(
      {super.key, required this.url, required this.title, this.startAt = 0});

  final String url;
  final String title;
  final int startAt;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: SafeArea(child: InAppWebPlayer(url: url, startAt: startAt)),
    );
  }
}
