import CoreText
import UIKit
import WebKit
import FlowVoiceCore

/// The emoji keys. A web view draws them, as in OpenWhispr's keyboard: drawn by UIKit, the whole set would
/// use more memory than iOS allows a keyboard, while a web view keeps the pictures in its own process.
final class KeyboardEmojiPanel: UIView, WKNavigationDelegate {
    var onPick: ((String) -> Void)?
    var onDelete: ((Bool) -> Void)?
    var onLetters: (() -> Void)?
    var onSearch: ((Bool) -> Void)?

    /// The field and one row of results, above the letters.
    static let searchHeight: CGFloat = 98
    private(set) var isSearching = false
    private(set) var query = ""

    private static let recentsKey = "keyboard.emoji.recents", tonesKey = "keyboard.emoji.tones"
    private let store = AppGroupConstants.sharedDefaults
    private let groups: [[Emoji]]
    private let all: [Emoji]
    private var recents: [String]
    private var web: WKWebView!
    private var isReady = false
    private let opened = CACurrentMediaTime()
    /// Seconds until the first emoji could be shown, for the simulator check.
    private(set) var loadTime: Double?
    private var section = 0
    private var theme = KeyboardTheme.dark

    private let field = UIButton(type: .custom)
    private let fieldIcon = UIImageView(image: UIImage(systemName: "magnifyingglass", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)))
    private let fieldText = UILabel()
    private let closeSearch = UIButton(type: .system)
    private let title = UILabel()
    private let empty = UILabel()
    private let letters = UIButton(type: .system)
    private let delete = UIButton(type: .system)
    private let mark = UIView()
    private var tabs: [UIButton] = []

    override init(frame: CGRect) {
        groups = EmojiCatalog.load().map { $0.filter { !$0.isNew || Self.canDraw($0.text) } }
        all = groups.flatMap { $0 }
        recents = store.stringArray(forKey: Self.recentsKey) ?? []
        super.init(frame: frame)
        section = recents.isEmpty ? 1 : 0
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.userContentController.add(Messages(self), name: "emoji")
        web = WKWebView(frame: .zero, configuration: setup)
        web.navigationDelegate = self
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.showsHorizontalScrollIndicator = false
        web.scrollView.alwaysBounceVertical = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        addSubview(web)

        field.layer.cornerCurve = .continuous
        field.accessibilityLabel = "Search emoji"
        field.addAction(UIAction { [weak self] _ in if let self, !self.isSearching { self.onSearch?(true) } }, for: .touchUpInside)
        fieldText.font = .systemFont(ofSize: 16)
        fieldText.lineBreakMode = .byTruncatingHead
        field.addSubview(fieldIcon)
        field.addSubview(fieldText)
        closeSearch.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        closeSearch.accessibilityLabel = "Close search"
        closeSearch.addAction(UIAction { [weak self] _ in self?.onSearch?(false) }, for: .touchUpInside)
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        empty.font = .systemFont(ofSize: 15)
        empty.textAlignment = .center
        empty.text = "No emoji found"
        letters.setTitle("ABC", for: .normal)
        letters.titleLabel?.font = .systemFont(ofSize: 16)
        letters.accessibilityLabel = "letters"
        letters.addAction(UIAction { [weak self] _ in self?.onLetters?() }, for: .touchUpInside)
        delete.setImage(UIImage(systemName: "delete.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 19)), for: .normal)
        delete.accessibilityLabel = "delete"
        delete.addAction(UIAction { [weak self] _ in self?.onDelete?(true) }, for: .touchDown)
        delete.addAction(UIAction { [weak self] _ in self?.onDelete?(false) }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
        mark.layer.cornerCurve = .continuous
        [field, closeSearch, title, empty, letters, delete, mark].forEach(addSubview)
        let icons = ["clock", "face.smiling", "pawprint", "fork.knife", "soccerball", "car", "lightbulb", "music.note", "flag"]
        for (index, icon) in icons.enumerated() {
            let tab = UIButton(type: .system)
            tab.setImage(UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15)), for: .normal)
            tab.accessibilityLabel = index == 0 ? "Frequently used" : EmojiCatalog.titles[index - 1]
            tab.addAction(UIAction { [weak self] _ in self?.go(to: index) }, for: .touchUpInside)
            addSubview(tab)
            tabs.append(tab)
        }
        load()
        update()
    }

    required init?(coder: NSCoder) { nil }

    func close() { web.configuration.userContentController.removeAllScriptMessageHandlers() }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        overrideUserInterfaceStyle = theme.isDark ? .dark : .light
        field.backgroundColor = theme.isDark ? UIColor(white: 1, alpha: 0.13) : UIColor(white: 0, alpha: 0.08)
        mark.backgroundColor = theme.isDark ? UIColor(white: 1, alpha: 0.2) : UIColor(white: 0, alpha: 0.11)
        [title, empty].forEach { $0.textColor = theme.secondary }
        fieldIcon.tintColor = theme.secondary
        closeSearch.tintColor = theme.secondary
        letters.setTitleColor(theme.text, for: .normal)
        delete.tintColor = theme.text
        update()
    }

    // MARK: Search
    func setSearching(_ on: Bool) {
        isSearching = on
        query = ""
        update()
        setNeedsLayout()
        showResults()
        if !on { go(to: recents.isEmpty ? 1 : 0) }
    }
    func type(_ text: String) { query += text; update(); showResults() }
    func deleteTyped() { if !query.isEmpty { query.removeLast(); update(); showResults() } }

    private func showResults() {
        let found = isSearching ? (query.isEmpty ? recents.map { cell($0, find($0)) } : EmojiCatalog.search(query, in: all).map { cell(nil, $0) }) : []
        empty.isHidden = !(isSearching && !query.isEmpty && found.isEmpty)
        run("strip(\(Self.quoted(found.joined())),\(isSearching))")
    }

    // MARK: Layout
    private func update() {
        title.text = (section == 0 ? "Frequently used" : EmojiCatalog.titles[section - 1]).uppercased()
        fieldText.text = isSearching && !query.isEmpty ? query + "|" : "Search Emoji"
        fieldText.textColor = isSearching && !query.isEmpty ? theme.text : theme.secondary
        field.accessibilityValue = query
        closeSearch.isHidden = !isSearching
        ([title, letters, delete, mark] + tabs).forEach { $0.isHidden = isSearching }
        if !isSearching { empty.isHidden = true }
        for (index, tab) in tabs.enumerated() {
            tab.tintColor = index == section ? theme.text : theme.secondary
            tab.isEnabled = index > 0 || !recents.isEmpty
            tab.accessibilityTraits = index == section ? [.button, .selected] : .button
        }
        placeMark()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width, height = bounds.height
        guard width > 0, height > 0 else { return }
        let low = height < 220
        let top: CGFloat = low ? 4 : 8, tall: CGFloat = low ? 30 : 36
        field.frame = CGRect(x: 10, y: top, width: width - 20 - (isSearching ? 38 : 0), height: tall)
        field.layer.cornerRadius = tall / 2
        fieldIcon.frame = CGRect(x: 12, y: (tall - 18) / 2, width: 18, height: 18)
        fieldIcon.contentMode = .center
        fieldText.frame = CGRect(x: 36, y: 0, width: field.bounds.width - 48, height: tall)
        closeSearch.frame = CGRect(x: width - 46, y: top, width: 40, height: tall)
        if isSearching {
            web.frame = CGRect(x: 0, y: top + tall + 4, width: width, height: max(1, height - top - tall - 6))
        } else {
            let bar: CGFloat = low ? 32 : 40
            title.isHidden = low
            title.frame = CGRect(x: 14, y: top + tall + 5, width: width - 28, height: 16)
            let start = low ? top + tall + 2 : title.frame.maxY + 2
            web.frame = CGRect(x: 0, y: start, width: width, height: max(1, height - bar - 4 - start))
            let side: CGFloat = width > 500 ? 80 : 50, y = height - bar - 2
            letters.frame = CGRect(x: 2, y: y, width: side, height: bar)
            delete.frame = CGRect(x: width - side - 2, y: y, width: side, height: bar)
            let each = min(52, (width - 2 * side - 8) / CGFloat(tabs.count))
            var x = (width - each * CGFloat(tabs.count)) / 2
            for tab in tabs { tab.frame = CGRect(x: x, y: y, width: each, height: bar); x += each }
        }
        empty.frame = web.frame
        placeMark()
        size()
    }
    private func placeMark() {
        let tab = tabs[section].frame, side = min(30, tab.height - 4)
        mark.frame = CGRect(x: tab.midX - side / 2, y: tab.midY - side / 2, width: side, height: side)
        mark.layer.cornerRadius = side / 2
        insertSubview(mark, belowSubview: tabs[0])
    }

    private func size() {
        let height = web.bounds.height
        guard height > 1 else { return }
        let rows = isSearching ? 1 : max(1, min(5, Int(height / 38)))
        let cell = (height / CGFloat(rows)).rounded(.down)
        run("size(\(bounds.width > 500 ? 58 : 48),\(cell),\(rows),\(min(34, max(24, (cell * 0.78).rounded()))))")
    }

    private func go(to index: Int) {
        guard index > 0 || !recents.isEmpty else { return }
        section = index
        update()
        run("go(\(index))")
    }

    // MARK: The page
    private func find(_ text: String) -> Emoji? {
        let plain = Self.bare(text)
        return all.first { Self.bare($0.text) == plain }
    }
    private static func bare(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { !(0x1F3FB...0x1F3FF).contains($0.value) && $0.value != 0xFE0F }))
    }
    /// `shown` keeps a recent emoji as it was typed.
    private func cell(_ shown: String?, _ emoji: Emoji?) -> String {
        let base = emoji?.text ?? shown ?? ""
        return "<button aria-label=\"\(emoji?.name ?? base)\"\(emoji?.hasTones == true ? " t" : "")\(shown == nil ? "" : " r") b=\"\(base)\">\(shown ?? base)</button>"
    }
    private static func quoted(_ text: String) -> String {
        (try? JSONEncoder().encode(text)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }
    private func run(_ script: String) {
        if isReady { web.evaluateJavaScript(script, completionHandler: nil) }
    }
    private func load() {
        isReady = false
        // The first group alone, so that it shows at once. The others follow.
        let first = recents.map { cell($0, find($0)) }.joined()
        let sections = ([first, group(0)] + groups.dropFirst().map { _ in "" }).map { "<section>\($0)</section>" }.joined()
        web.loadHTMLString(Self.head + "<main>\(sections)</main><div id=s></div><div id=t></div><script>\(Self.script)</script>", baseURL: nil)
    }
    private func group(_ index: Int) -> String { groups[index].map { cell(nil, $0) }.joined() }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isReady = true
        if loadTime == nil { loadTime = CACurrentMediaTime() - opened }
        let tones = store.dictionary(forKey: Self.tonesKey) as? [String: String] ?? [:]
        if let data = try? JSONSerialization.data(withJSONObject: tones), let json = String(data: data, encoding: .utf8) { run("tones=\(json);paint()") }
        size()
        showResults()
        if !isSearching { run("go(\(section))") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            let rest = self.groups.indices.dropFirst().map(self.group)
            guard let data = try? JSONEncoder().encode(rest), let json = String(data: data, encoding: .utf8) else { return }
            self.run("fill(\(json))")
            if self.section > 1, !self.isSearching { self.run("go(\(self.section))") }
        }
    }
    /// The page is this keyboard's own text, and nothing in it may lead elsewhere.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load() }

    fileprivate func receive(_ body: Any) {
        guard let message = body as? [String: Any] else { return }
        if let index = message["section"] as? Int, !isSearching, tabs.indices.contains(index), index != section {
            section = index
            update()
        }
        guard let picked = message["pick"] as? String, !picked.isEmpty else { return }
        if let base = message["base"] as? String, let tone = message["tone"] as? String {
            var tones = store.dictionary(forKey: Self.tonesKey) as? [String: String] ?? [:]
            tones[base] = tone
            store.set(tones, forKey: Self.tonesKey)
        }
        // The page shows the new order next time, so that nothing moves under the finger.
        recents = EmojiCatalog.recents(recents, adding: picked)
        store.set(recents, forKey: Self.recentsKey)
        tabs[0].isEnabled = true
        onPick?(picked)
    }

    /// For the simulator check.
    func pressFirst(_ done: @escaping (Bool) -> Void) {
        web.evaluateJavaScript("(function(){var b=document.querySelector(document.body.className?'#s button':'main section:nth-child(2) button');if(b)b.click();return !!b})()") { result, _ in done(result as? Bool == true) }
    }

    /// One picture in Apple's emoji font. Otherwise the system shows a box, or the parts side by side.
    private static func canDraw(_ text: String) -> Bool {
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 16, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun], runs.count == 1, CTRunGetGlyphCount(runs[0]) == 1,
              let used = (CTRunGetAttributes(runs[0]) as NSDictionary)[kCTFontAttributeName as String] else { return false }
        return CTFontCopyPostScriptName(used as! CTFont) as String == "AppleColorEmoji"
    }

    /// The web view keeps its handler alive, so this one does not keep the panel.
    private final class Messages: NSObject, WKScriptMessageHandler {
        weak var panel: KeyboardEmojiPanel?
        init(_ panel: KeyboardEmojiPanel) { self.panel = panel }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) { panel?.receive(message.body) }
    }

    private static let head = """
    <!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
    <meta http-equiv=Content-Security-Policy content="default-src 'none';style-src 'unsafe-inline';script-src 'unsafe-inline'"><meta name=color-scheme content="light dark">
    <style>:root{color-scheme:light dark;--w:48px;--h:40px;--n:4;--f:30px}*{box-sizing:border-box}
    html,body{margin:0;height:100%;background:transparent;overflow-y:hidden;touch-action:pan-x;-webkit-user-select:none;-webkit-touch-callout:none;-webkit-tap-highlight-color:transparent;font-family:"Apple Color Emoji"}
    body{padding:0 8px;width:max-content;min-width:100%}main{display:flex;width:max-content}
    section,#s{display:grid;grid-auto-flow:column;grid-template-rows:repeat(var(--n),var(--h));grid-auto-columns:var(--w)}section{margin-right:18px}section:empty{display:none}
    #s,.q main{display:none}.q #s{display:grid}
    button{appearance:none;border:0;margin:0;padding:0;background:transparent;width:var(--w);height:var(--h);font:var(--f)/1 "Apple Color Emoji";border-radius:10px}
    button.p{background:rgba(118,118,128,.28)}
    #t{display:none;position:fixed;padding:4px;border-radius:14px;background:light-dark(#fff,#48484a);box-shadow:0 2px 14px rgba(0,0,0,.35)}
    #t button{width:44px;height:44px;font-size:32px}#t button.p{background:#007aff}</style>
    """

    private static let script = """
    var tones={},grid=document.querySelector('main'),strip_=document.getElementById('s'),pop=document.getElementById('t'),
      list=grid.children,held=null,touch=null,timer=0,at=-1,still=-1,busy=false;
    function post(m){webkit.messageHandlers.emoji.postMessage(m)}
    function toned(b,n){var c=Array.from(b),r=c.slice(1);if(r[0]==='\\ufe0f')r.shift();return c[0]+String.fromCodePoint(0x1F3FB+n)+r.join('')}
    function paintOne(e){if(!e.hasAttribute('r')&&tones[e.getAttribute('b')])e.textContent=tones[e.getAttribute('b')]}
    function paint(){document.querySelectorAll('button[t]').forEach(paintOne)}
    function fill(rest){rest.forEach(function(html,i){list[i+2].innerHTML=html});paint()}
    function shut(){pop.style.display='none';pop.textContent='';held=null}
    function size(w,h,n,f){var s=document.documentElement.style;s.setProperty('--w',w+'px');s.setProperty('--h',h+'px');s.setProperty('--n',n);s.setProperty('--f',f+'px');shut();if(at>=0)go(at)}
    function strip(html,on){shut();strip_.innerHTML=html;strip_.querySelectorAll('button[t]').forEach(paintOne);document.body.className=on?'q':'';window.scrollTo(0,0)}
    function go(i){var s=list[i];if(!s||!s.childNodes.length)return;shut();at=i;window.scrollTo(Math.max(0,s.offsetLeft-8),0);still=window.scrollX}
    function open_(b){held=b;pop.textContent='';var base=b.getAttribute('b');[base].concat([0,1,2,3,4].map(function(n){return toned(base,n)})).forEach(function(x){var o=document.createElement('button');o.textContent=x;pop.appendChild(o)});
      pop.style.display='flex';var r=b.getBoundingClientRect(),w=pop.offsetWidth,h=pop.offsetHeight,y=r.top-h-4;if(y<2)y=r.bottom+4;if(y+h>innerHeight-2)y=Math.max(0,(innerHeight-h)/2);
      pop.style.left=Math.max(4,Math.min(r.left+r.width/2-w/2,innerWidth-w-4))+'px';pop.style.top=y+'px'}
    function option(x,y){var r=pop.getBoundingClientRect(),f=null;if(y<r.top-30||y>r.bottom+30)return null;[].forEach.call(pop.children,function(o){var q=o.getBoundingClientRect();if(x>=q.left&&x<q.right)f=o});return f}
    function light(o){[].forEach.call(pop.children,function(c){c.classList.toggle('p',c===o)})}
    function choose(o){var b=held.getAttribute('b'),x=o.textContent;tones[b]=x;paint();shut();post({pick:x,base:b,tone:x})}
    document.addEventListener('touchstart',function(e){still=-1;if(touch)return;var p=e.changedTouches[0],b=e.target.closest('button');
      if(held){if(!b||b.parentNode!==pop)shut();else light(b);touch={id:p.identifier,done:true};if(b&&b.parentNode===pop)touch.done=false,touch.pop=true;return}
      if(!b)return;touch={id:p.identifier,b:b,x:p.clientX,y:p.clientY};b.classList.add('p');
      if(b.hasAttribute('t'))timer=setTimeout(function(){if(touch&&touch.b===b&&!touch.done){touch.pop=true;open_(b)}},400)},{passive:true});
    document.addEventListener('touchmove',function(e){if(!touch)return;var p=[].find.call(e.changedTouches,function(q){return q.identifier===touch.id});if(!p)return;
      if(touch.pop&&held){e.preventDefault();if(touch.slid||Math.abs(p.clientX-touch.x)>8||Math.abs(p.clientY-touch.y)>8||!touch.b){touch.slid=true;light(option(p.clientX,p.clientY))}return}
      if(Math.abs(p.clientX-touch.x)>8||Math.abs(p.clientY-touch.y)>8){clearTimeout(timer);touch.done=true;if(touch.b)touch.b.classList.remove('p')}},{passive:false});
    document.addEventListener('touchend',function(e){if(!touch)return;var p=[].find.call(e.changedTouches,function(q){return q.identifier===touch.id});if(!p)return;
      var u=touch;touch=null;clearTimeout(timer);if(u.b)u.b.classList.remove('p');
      if(u.pop||u.done)e.preventDefault();if(u.pop&&held){var o=u.slid||!u.b?option(p.clientX,p.clientY):null;if(o)choose(o)}},{passive:false});
    document.addEventListener('touchcancel',function(){clearTimeout(timer);if(touch&&touch.b)touch.b.classList.remove('p');touch=null},{passive:true});
    document.addEventListener('click',function(e){var b=e.target.closest('button');if(!b)return;if(b.parentNode===pop){if(held)choose(b);return}shut();post({pick:b.textContent})});
    window.addEventListener('scroll',function(){if(busy||document.body.className)return;busy=true;requestAnimationFrame(function(){busy=false;if(still>=0&&Math.abs(window.scrollX-still)<2)return;
      if(held&&!touch)shut();var x=window.scrollX+40,n=-1;for(var i=0;i<list.length;i++)if(list[i].childNodes.length&&list[i].offsetLeft<=x)n=i;if(n>=0&&n!==at){at=n;post({section:n})}})},{passive:true});
    """
}
