var win, doc

is-scope = -> /^:scope[ .:\[#]|^:scope$/.exec it
_fetch = (u, c) ->
  if csp.__node and fs? and !/^https?:/.exec(u) =>
    return new Promise (res, rej) ->
      fs.read-file u, (e, b) -> if e => rej e else res b.toString!
  (ret) <- fetch u, c .then _
  if ret and ret.ok => return ret.text!
  if !ret => return Promise.reject(new Error("404") <<< {name: \lderror, id: 404})
  ret.clone!text!then (t) ->
    i = ret.status or 404
    e = new Error("#i #t") <<< {name: \lderror, id: i, message: t}
    try
      if (j = JSON.parse(t)) and j.name == \lderror => e <<< j <<< {json: j}
    catch err
    return Promise.reject e

csp = (a, b, c, d) ->
  if !csp.default => csp.default = new csp.converter!
  csp.default.convert a, b, c, d

csp.env = -> [win, doc] := [it, it.document]
csp.id = (o) ->
  path = o.path or if o.type == \js => \index.min.js else if o.type == \css => \index.min.css else \index.html
  o.id or o.url or "#{if o.ns => "#{o.ns}:" else ''}#{o.name}@#{o.version or 'main'}:#path"
csp.scope = (o) ->
  # legacy scope generator. to be deleted
  #"csp-#{@counter++}-#{Math.random!toString(36)substring(2,7)}"
  # the scope goes unquoted into attribute selectors ( `[scope~=...]` ), so it must be a css identifier:
  # base64's `+` and `/` ( e.g. from a `~` in a version range ) are not, and the whole rule would be dropped.
  # `=` is padding only at the end, so mapping both `=` and `/` to `_` can't make two ids collide.
  o.scope or ('_' + btoa(csp.id(o)).replace(/=/g,'_').replace(/\+/g,'-').replace(/\//g,'_'))

# lib spec:
#  - id ( can be autogen )
#  - url
#  - name, version, path
#  - scope
#  - inited: true if style is active.
#  - code: css code for this lib
csp._cache = {}
csp._ver = {map: {}, list: {}}
csp.cache = (o) ->
  if typeof(o) == \string => o = {url: o}
  if !o.id => o.id = csp.id o
  if @_cache[o.id] => return that
  if o.id and !o.name =>
    k = o.id.split(':')
    if k.length <= 2 => [nv,p,s] = k else [s,nv,p] = k
    if !(ret = /^(@?[^@]+)(?:@([^:]+))?$/.exec(nv)) => ret = ['',o.id,'']
    n = ret.1
    v = ret.2
  else [s,n,v,p] = [o.ns, o.name, o.version or '', o.path or '']
  if /^[0-9.]+$/.exec v =>
    if @_ver.map{}[n][v] => v = that
    if @_cache[csp.id({name: n, version: v, path: p})] => return that
    for i from 0 til @_ver.list[][n].length =>
      ver = @_ver.list[n][i]
      if !semver.fit(ver, v) => continue
      @_ver.map[n][v] = ver
      o.id = csp.id {ns: s, name: n, version: ver, path: p}
      if @_cache[o.id] => return that
  if !(v in @_ver.list[][n]) => @_ver.list[n].push v
  return @_cache[o.id] = o

# css is parsed in a blank iframe so it never applies to this page. inside a sandboxed frame without
# `allow-same-origin` that iframe gets an origin of its own and `contentDocument` is null: parse with a
# constructable stylesheet instead ( not attached to any document ), or, where there is none, with a
# style element whose media never matches.
csp.converter = (opt={}) ->
  @scope-test = opt.scope-test
  @node = doc.createElement("style")
  @_idx = 0 # use for comment refreshing
  ifr = doc.createElement("iframe")
  ifr.setAttribute \title, "for csscope parsing"
  ifr.style <<< display: \none
  ifr.src = \about:blank
  if doc.body => doc.body.appendChild ifr
  if (idoc = try ifr.contentDocument catch e => null) and idoc.body =>
    @iframe = ifr
    idoc.body.appendChild @node
    return @
  if ifr.parentNode => ifr.parentNode.removeChild ifr
  if typeof(CSSStyleSheet) == \function and CSSStyleSheet.prototype.replaceSync =>
    @sheet = try new CSSStyleSheet! catch e => null
  if !@sheet =>
    @node.setAttribute \media, 'not all'
    (doc.head or doc.documentElement).appendChild @node
  @

csp.converter.prototype = Object.create(Object.prototype) <<< do
  # get all names that we need to scope. For now only animationName is needed
  get-names: (rules, defs = {}) ->
    for rule in rules =>
      if rule.name => defs[rule.name] = true
      else if rule.cssRules => @get-names(rule.cssRules, defs)
    return defs
  # scope: css selector rule from user
  # scope-test: rule for identifying if some node is scoped ( as the root element of a scope )
  _convert: (rules, scope-rule, name, scope-test, defs = {}) ->
    ret = ""
    for rule in rules =>
      # rule with animationName defined
      # we have to parse `animation` if `animationName` doesn't exist,
      # which is possible for nodejs environment.
      # TODO: our current implementation may be wrong in some edge cases.
      # for more information:
      #   https://www.w3.org/TR/css-animations-1/#example-f4782312
      if rule.style =>
        if defs[rule.style.animationName] =>
          rule.style.animationName = "#{name}__#{rule.style.animationName}"
        else if rule.style.animation =>
          matched = false
          rule.style.animation = rule.style.animation.split(' ').map(->
            if matched or !defs[it] => return it
            matched = true
            return "#{name}__#{it}"
          ).join(' ')

      # general rule
      if rule.selectorText =>
        if !scope-test =>
          # vue favor ( affect child even if scoped)
          sel = rule
            .selectorText.split(',').map(->it.trim!)
            .map(-> if is-scope it => it.replace(/^:scope/, scope-rule) else "#scope-rule #it")
            .join(',')
        else
          # css module favor ( only in scope )
          sel = rule.selectorText.split(',').map(->it.trim!)
            .map ->
              if is-scope(it) => return it.replace(/^:scope/, scope-rule)
              [h,...t] = it.split(' ').map(->it.trim!).filter(->it)
              [h1,h2] = if /^[a-zA-Z]/.exec(h) => [h,''] else ['',h]
              # pseudo element
              return if /:[a-z-]+$/.exec(it)
                "#scope-rule :not(#scope-test) #it," +
                "#scope-rule > #h1#h2 #{t.join(' ')}"
              else
                "#scope-rule :not(#scope-test) #it," +
                "#scope-rule > #h1:not(#scope-test)#h2 #{t.join(' ')}"
            .join(',')
        ret += """#sel{#{rule.style.cssText}}"""
        # turns out that we don't have to iterate all styles - cssText just works for that
        /*
        ret += """
        #sel {
          #{Array.from(rule.style).map(-> "#it:#{rule.style.getPropertyValue(it)}#{if rule.style.getPropertyPriority(it) == 'important' => '!important' else ''}").join(';')}
        }
        """
        */
        rule.selectorText = sel
      # animation
      else if rule.name =>
        sel = rule.name.split(',').map(->it.trim!).map(-> "#{name}__#it").join(',')
        rule.name = sel
        ret += """
        @keyframes #{sel} {
          #{Array.from(rule.cssRules).map(-> it.cssText).join(\\n)}
        }
        """
      # recursive definition
      else if rule.cssRules =>
        code = @_convert(rule.cssRules, scope-rule, name, scope-test, defs)
        ret += """
        @media #{rule.conditionText} {
          #{code}
        }
        """
    return ret


  convert: (a, b, c, d) ->
    {name, css, rule, scope-test} = opt = if typeof(a) == \object => a else {name: a, css: b, rule: c, scope-test: d}
    if !rule => rule = ".#name"
    if !name => name = rule
    if !scope-test => scope-test = @scope-test
    rules = if typeof(css) == \object => css
    # a constructable sheet re-parses on every replaceSync, so no comment trick is needed.
    # NOTE @import rules are dropped by replaceSync ( they aren't allowed in constructable sheets ).
    else if @sheet =>
      @sheet.replaceSync(css or '')
      @sheet.cssRules
    else
      # if css == textContent, rules won't be updated and will be the patched rules
      # but we need a raw, plain rules, so we simply add a different comment to force update
      @node.textContent = (css or '') + "/*#{@_idx++}*/"
      @node.sheet.cssRules
    defs = @get-names rules, {}
    return @_convert(rules, rule, name, scope-test, defs) or ''

csp.manager = (o = {}) ->
  @attr-name = "csscope"
  @_cache = {}
  @converter = new csp.converter!
  @counter = 0
  @registry(o.registry or "/assets/lib/")
  @init!
  @

csp.manager.prototype = Object.create(Object.prototype) <<< do
  cache: (o) ->
    if typeof(o) == \string => o = {url: o}
    if !o.id => o.id = csp.id o
    if @_cache[o.id] => return that
    return @_cache[o.id] = csp.cache o

  _ref: (o) ->
    if typeof(o) == \string => o = {url: o}
    # promise from r(o) is deprecated. but if it is, url:r(o) is kinda weird. but ...
    if typeof(r = @_reg.url or @_reg) == \function => o = {} <<< o <<< {url: r o}
    # ... it will be return directly since then @_reg.fetch won't exist.
    return if @_reg.fetch => @_reg.fetch(o) else o.url

  registry: (v) ->
    if typeof(v) == \string =>
      if v[* - 1] == \/ => v = v.substring(0, v.length - 1)
      @_reg = ((v) -> (o) -> "#{v}/#{o.name}/#{o.version or 'main'}/#{o.path or 'index.min.css'}") v
    else @_reg = v

  init: ->
    if @inited => return
    @inited = true
    @style-node = doc.createElement \style
    @style-node.setAttribute \type, \text/css
    @style-node.setAttribute \data-name, "csscope.manager"
    @style-content = []
    doc.body.appendChild @style-node

  scope: (node, urls = []) ->
    ret = @get urls
    node.classList.add.apply node.classList, ret.map(-> it.scope)
    return ret

  get: (libs = []) ->
    (if Array.isArray(libs) => libs else [libs])
      .map ~> @cache it
      .filter -> it.scope

  load: (libs, scope-test, bundle) ->
    libs = (if Array.isArray(libs) => libs else [libs]).map (o) ~> @cache o
    code = []
    Promise
      .all(
        libs.map (o, idx) ~>
          if o.inited => return Promise.resolve!
          # predefined libs with code + scope, but not inited. code must be scoped.
          if o.scope and o.code =>
            o.inited = true
            code.push [o.code, idx]
            return Promise.resolve!

          ref = @_ref o
          p = if ref.then => ref.then ~>
            @cache(o <<< id: undefined, version: it.version)
            return it
          else _fetch ref, {method: \GET} .then -> {content: it}
          p.then ({content}) ~>
            o <<<
              inited: true
              scope: csp.scope o
              code: @converter.convert {css: content, name: o.scope, scope-test}
            code.push [o.code, idx]
      )
      .then ~>
        if bundle => return libs
        _code = code
          .sort (a,b) -> if a.1 > b.1 => 1 else if a.1 < b.1 => -1 else 0
          .map -> it.0

        @style-content.push.apply @style-content, _code
        @style-node.textContent = @style-content.join(\\n)
        @get libs

csp.env if self? => self else globalThis
