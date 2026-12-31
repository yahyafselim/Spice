import WebKit

// Only the audit script executes. Workspace markup enters through an inert template.
@MainActor enum LayoutAudit {
    static func inspect(_ path: String, in workspace: Workspace) async throws -> String {
        guard path.lowercased().hasSuffix(".html") else { throw SpiceError("Choose a local HTML file.") }
        let html = try workspace.auditText(path)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        defer { web.stopLoading() }
        web.loadHTMLString("""
        <!doctype html><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <meta http-equiv="x-dns-prefetch-control" content="off"><body></body>
        """, baseURL: nil)
        for _ in 0..<100 {
            if !web.isLoading { break }
            try await Task.sleep(for: .milliseconds(30))
        }
        guard !web.isLoading else { throw SpiceError("Offline renderer timed out.") }
        let world = WKContentWorld.defaultClient
        let prepare = """
        if (!document.querySelector('meta[content*="default-src"]')) throw Error('Missing offline policy');
        const template = document.createElement('template');
        template.innerHTML = markup;
        const root = template.content;
        const links = [...root.querySelectorAll('link[rel~="stylesheet"]')].map(el=>el.getAttribute('href') || '');
        root.querySelectorAll('script,meta,base,iframe,frame,object,embed,portal,link:not([rel~="stylesheet"]),audio,video,source').forEach(el=>el.remove());
        for (const el of root.querySelectorAll('*')) {
          for (const attr of [...el.attributes]) {
            if (/^on|^(src|srcset|ping|action|formaction|poster|xlink:href)$/i.test(attr.name)) el.removeAttribute(attr.name);
          }
        }
        globalThis.auditTemplate = template;
        return links;
        """
        let links = try await web.callAsyncJavaScript(prepare, arguments: ["markup":html], in: nil, contentWorld: world) as? [String] ?? []
        let parent = (path as NSString).deletingLastPathComponent
        var styles: [String] = []
        var results: [String] = []
        for link in links.prefix(8) {
            var file = String(link.prefix { $0 != "?" && $0 != "#" })
            while file.hasPrefix("./") { file.removeFirst(2) }
            if !file.contains(":"), !file.hasPrefix("/"), file.lowercased().hasSuffix(".css"),
               let css = try? workspace.auditText(parent.isEmpty ? file : parent + "/" + file) {
                styles.append(css)
            } else {
                styles.append("")
                results.append("Stylesheet unavailable: " + link.prefix(100))
            }
        }
        if links.count > 8 { results.append("Only the first eight stylesheets were inspected.") }
        let mount = """
        const root = globalThis.auditTemplate.content;
        [...root.querySelectorAll('link')].forEach((link,i)=>{
          const style = document.createElement('style');
          style.textContent = styles[i] || '';
          style.media = link.media;
          link.replaceWith(style);
        });
        document.body.replaceChildren(root);
        return true;
        """
        _ = try await web.callAsyncJavaScript(mount, arguments: ["styles":styles], in: nil, contentWorld: world)
        for width in [390,1280] {
            web.setFrameSize(NSSize(width: width, height: 844))
            try await Task.sleep(for: .milliseconds(60))
            guard let report = try await web.callAsyncJavaScript(measure, arguments: [:], in: nil, contentWorld: world) as? [String],
                  report.first == String(width) else { throw SpiceError("Could not verify the rendered viewport.") }
            results += report.dropFirst().map { "\(width)px · " + $0 }
        }
        return results.isEmpty ? "No flagged issues at 390 and 1280px (static markup and CSS only)." : results.joined(separator: "\n")
    }

    private static let measure = """
    const issues = new Set(), width = innerWidth;
    function label(el) {
      const parts=[];
      for (let node=el;node && node!==document.body && parts.length<4;node=node.parentElement) {
        const token = node.id ? '#'+node.id : [...node.classList].map(c=>'.'+c).join('');
        parts.unshift(node.localName+token.slice(0,60));
        if (node.id) break;
      }
      return parts.join(' > ');
    }
    // Report matching author declarations in source order. Computed style
    // remains authoritative when specificity, inheritance or layers differ.
    function colorRules(el) {
      const matches=[];
      function collect(rules, scope='') {
        for (const rule of rules) {
          if (rule instanceof CSSMediaRule) {
            if (matchMedia(rule.conditionText).matches) collect(rule.cssRules,rule.conditionText);
          } else if (rule instanceof CSSSupportsRule) {
            if (CSS.supports(rule.conditionText)) collect(rule.cssRules,scope);
          } else if (rule instanceof CSSStyleRule && rule.style.color) {
            try {
              if (el.matches(rule.selectorText)) matches.push((scope ? scope+' ' : '')+rule.selectorText+' → '+rule.style.color+(rule.style.getPropertyPriority('color')?' !important':''));
            } catch {}
          }
        }
      }
      for (const sheet of document.styleSheets) {
        if (!sheet.disabled && (!sheet.media.length || matchMedia(sheet.media.mediaText).matches)) collect(sheet.cssRules);
      }
      if (el.style.color) matches.push('inline → '+el.style.color);
      return matches.length>1 ? ' Multiple matching color rules in source order: '+matches.slice(-4).join(' | ').slice(0,340)+'. Resolve the cascade before changing colors.' : '';
    }
    function repair(color,bg,minimum) {
      const from=color.slice(4,-1).split(',').map(Number);
      for (let i=1;i<=100;i++) {
        for (const target of [0,255]) {
          const rgb=from.map(c=>Math.round(c+(target-c)*i/100));
          const fg=lum('rgb('+rgb.join(',')+')');
          if ((Math.max(bg,fg)+.05)/(Math.min(bg,fg)+.05)>=minimum)
            return '#'+rgb.map(n=>n.toString(16).padStart(2,'0')).join('');
        }
      }
    }
    if (document.documentElement.scrollWidth > width + 1) issues.add('Horizontal overflow by '+(document.documentElement.scrollWidth-width)+'px');
    const lum = color => {
      if (!color.startsWith('rgb(')) return null;
      const [r,g,b] = color.slice(4,-1).split(',').map(v=>+v/255).map(v=>v<=.04045?v/12.92:((v+.055)/1.055)**2.4);
      return .2126*r+.7152*g+.0722*b;
    };
    if (!document.body.innerText.trim()) issues.add('No static text rendered. Dynamic content requires separate testing.');
    for (const el of document.body.querySelectorAll('*')) {
      if (issues.size >= 10) break;
      const rect = el.getBoundingClientRect(), s = getComputedStyle(el);
      if (!rect.width || !rect.height || s.visibility==='hidden') continue;
      const id = label(el);
      if (rect.right > width+1 && document.documentElement.scrollWidth>width+1) issues.add(id+' extends past viewport');
      if (s.overflowX==='hidden' && el.scrollWidth>el.clientWidth+2 && s.textOverflow!=='ellipsis') issues.add(id+' may clip content');
      if (el.matches('img:not([alt])')) issues.add(id+' needs alt or empty alt for decoration');
      if (el.matches('button,a[href],input,textarea,select,[role=button]')) {
        if (!(el.innerText?.trim() || el.labels?.length || el.getAttribute('aria-label') || el.getAttribute('aria-labelledby') || el.title || el.querySelector('img[alt]') || el.matches('input[type=submit],input[type=button]'))) issues.add(id+' lacks an apparent accessible name');
        if (el.matches('button,[role=button]') && Math.min(rect.width,rect.height)<24) issues.add(id+' target under 24px');
      }
      if (![...el.childNodes].some(n=>n.nodeType===3 && n.textContent.trim())) continue;
      let bg=null, surface;
      for (let p=el;p;p=p.parentElement) {
        const style=getComputedStyle(p);
        if (style.backgroundImage!=='none') break;
        if (style.backgroundColor==='rgba(0, 0, 0, 0)') continue;
        surface=style.backgroundColor; bg=lum(surface); break;
      }
      const fg=lum(s.color), size=parseFloat(s.fontSize);
      if (bg!==null && fg!==null) {
        const ratio=(Math.max(bg,fg)+.05)/(Math.min(bg,fg)+.05);
        const minimum=size>=24 || (size>=18.66 && +s.fontWeight>=700) ? 3 : 4.5;
        if (ratio < minimum) issues.add(id+' low contrast '+ratio.toFixed(2)+':1, '+s.color+' on '+surface+'. Try color: '+repair(s.color,bg,minimum)+' on this element for '+minimum+':1.'+colorRules(el));
      }
    }
    return [String(width),...issues];
    """
}
