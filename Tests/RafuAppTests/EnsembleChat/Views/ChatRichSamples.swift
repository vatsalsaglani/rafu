/// Made by a script from the prototype page
/// (`docs/plans/look-and-feel/rich-views/index.html`), not typed by hand.
enum ChatRichSamples {
    static let specs: [String: String] = [
        "dash": ##"""
        {"root":"root","state":{"tab":"overview","suites":[{"suite":"ChatRestore","tests":212,"failed":1,"seconds":31,"result":"failed"},{"suite":"ChatSendQueue","tests":96,"failed":1,"seconds":22,"result":"failed"},{"suite":"BoardState","tests":1840,"failed":0,"seconds":18,"result":"slow"},{"suite":"Voice","tests":604,"failed":0,"seconds":14,"result":"passed"},{"suite":"Markdown","tests":1310,"failed":0,"seconds":9,"result":"passed"},{"suite":"Terminal","tests":988,"failed":0,"seconds":7,"result":"passed"},{"suite":"Git","tests":1422,"failed":0,"seconds":4,"result":"passed"},{"suite":"Search","tests":2139,"failed":0,"seconds":2,"result":"passed"}],"files":[{"path":"Sources/RafuApp/EnsembleChat/Messaging/ChatSendQueue.swift","added":42,"removed":7},{"path":"Sources/RafuApp/EnsembleChat/Screen/ChatScreenModel.swift","added":18,"removed":3},{"path":"Tests/RafuAppTests/EnsembleChat/ChatRestoreTests.swift","added":31,"removed":12}]},"elements":{"root":{"type":"Stack","props":{"gap":"md"},"children":["tiles","tabs"]},"tiles":{"type":"Grid","props":{"columns":4,"gap":"sm"},"children":["c1","c2","c3","c4"]},"c1":{"type":"Card","props":{"variant":"outlined"},"children":["s1"]},"c2":{"type":"Card","props":{"variant":"outlined"},"children":["s2"]},"c3":{"type":"Card","props":{"variant":"outlined"},"children":["s3"]},"c4":{"type":"Card","props":{"variant":"outlined"},"children":["s4"]},"s1":{"type":"Stat","props":{"label":"Tests passed","value":8609,"delta":"+12","intent":"good"},"children":[]},"s2":{"type":"Stat","props":{"label":"Tests failed","value":2,"delta":"+2","intent":"critical"},"children":[]},"s3":{"type":"Stat","props":{"label":"Test time","value":107,"unit":"s","delta":"-4 s","intent":"good"},"children":[]},"s4":{"type":"Stat","props":{"label":"Disk image","value":48,"unit":"MB"},"children":[]},"tabs":{"type":"Tabs","props":{"tabs":[{"label":"Overview","value":"overview"},{"label":"Failed tests","value":"tests"},{"label":"Files","value":"files"}],"value":{"$bindState":"/tab"},"variant":"underline"},"children":["ov","ts","fl"]},"ov":{"type":"Stack","props":{"gap":"md"},"children":["stop","chart"],"visible":{"$state":"/tab","eq":"overview"}},"stop":{"type":"Alert","props":{"title":"Nothing is published","message":"Two tests failed in the release build, so the app is not signed.","type":"warning"},"children":[]},"chart":{"type":"BarChart","props":{"title":"Test time of each suite","data":{"$state":"/suites"},"x":"suite","y":"seconds","unit":"s","sort":"desc","height":"regular","summary":"Test time of eight suites. ChatRestore is the slowest with 31 seconds."},"children":[]},"ts":{"type":"Table","props":{"columns":[{"key":"suite","label":"Suite"},{"key":"tests","label":"Tests"},{"key":"failed","label":"Failed"},{"key":"seconds","label":"Seconds"}],"rows":[],"sortable":true,"caption":"Each of the two tests passes alone."},"children":["tsb"],"repeat":{"statePath":"/suites","key":"suite"},"visible":[{"$state":"/tab","eq":"tests"},{"$item":"failed","gt":0}]},"tsb":{"type":"Badge","props":{"text":{"$item":"result"},"variant":{"$cond":{"$item":"result","eq":"failed"},"$then":"critical","$else":{"$cond":{"$item":"result","eq":"slow"},"$then":"warning","$else":"good"}}},"children":[]},"fl":{"type":"DiffSummary","props":{"files":{"$state":"/files"}},"children":[],"visible":{"$state":"/tab","eq":"files"}}}}
        """##,
        "table": ##"""
        {"root":"root","state":{"show":"all","suites":[{"suite":"ChatRestore","tests":212,"failed":1,"seconds":31,"result":"failed"},{"suite":"ChatSendQueue","tests":96,"failed":1,"seconds":22,"result":"failed"},{"suite":"BoardState","tests":1840,"failed":0,"seconds":18,"result":"slow"},{"suite":"Voice","tests":604,"failed":0,"seconds":14,"result":"passed"},{"suite":"Markdown","tests":1310,"failed":0,"seconds":9,"result":"passed"},{"suite":"Terminal","tests":988,"failed":0,"seconds":7,"result":"passed"},{"suite":"Git","tests":1422,"failed":0,"seconds":4,"result":"passed"},{"suite":"Search","tests":2139,"failed":0,"seconds":2,"result":"passed"}]},"elements":{"root":{"type":"Stack","props":{"gap":"sm"},"children":["pick","t"]},"pick":{"type":"ButtonGroup","props":{"buttons":[{"label":"All","value":"all"},{"label":"Failed","value":"failed"},{"label":"Slow","value":"slow"},{"label":"Passed","value":"passed"}],"selected":{"$bindState":"/show"}},"children":[]},"t":{"type":"Table","props":{"columns":[{"key":"suite","label":"Suite"},{"key":"tests","label":"Tests"},{"key":"failed","label":"Failed"},{"key":"seconds","label":"Seconds"}],"rows":[],"sortable":true,"caption":"Release build, serial. A suite is slow above 15 seconds."},"children":["b"],"repeat":{"statePath":"/suites","key":"suite"},"visible":{"$or":[{"$state":"/show","eq":"all"},{"$item":"result","eq":{"$state":"/show"}}]},"slots":{"empty":["none"]}},"b":{"type":"Badge","props":{"text":{"$item":"result"},"variant":{"$cond":{"$item":"result","eq":"failed"},"$then":"critical","$else":{"$cond":{"$item":"result","eq":"slow"},"$then":"warning","$else":"good"}}},"children":[]},"none":{"type":"Text","props":{"text":"No suite has this result.","variant":"muted"},"children":[]}}}
        """##,
        "form": ##"""
        {"root":"root","state":{"form":{"channel":"Beta","when":"Now","notify":true,"note":""}},"elements":{"root":{"type":"Stack","props":{"gap":"md"},"children":["ch","when","tell","note","go"]},"ch":{"type":"Radio","props":{"label":"Release channel","name":"channel","options":["Beta","Stable"],"value":{"$bindState":"/form/channel"}},"children":[]},"when":{"type":"Select","props":{"label":"When","name":"when","options":["Now","Tonight at 23:00","Tomorrow morning"],"value":{"$bindState":"/form/when"}},"children":[]},"tell":{"type":"Switch","props":{"label":"Tell the testers","name":"notify","checked":{"$bindState":"/form/notify"}},"children":[]},"note":{"type":"Textarea","props":{"label":"Note for the release text","name":"note","rows":2,"placeholder":"Optional","value":{"$bindState":"/form/note"}},"children":[]},"go":{"type":"Button","props":{"label":"Put my answer in the message field","variant":"primary"},"children":[],"on":{"press":{"action":"draft_answer","params":{"fields":[{"label":"Release channel","value":{"$state":"/form/channel"}},{"label":"When","value":{"$state":"/form/when"}},{"label":"Tell the testers","value":{"$state":"/form/notify"}},{"label":"Note","value":{"$state":"/form/note"}}]}}}}}}
        """##,
        "live": ##"""
        {"root":"root","state":{"done":0,"ran":0,"failed":0,"stopped":false,"events":[{"time":"21:02","title":"Build started"}],"left":5},"elements":{"root":{"type":"Stack","props":{"gap":"md"},"children":["prog","nums","stop","tl"]},"prog":{"type":"Progress","props":{"value":{"$state":"/done"},"max":5,"label":{"$template":"${/done} of 5 steps done"}},"children":[]},"nums":{"type":"Grid","props":{"columns":3,"gap":"sm"},"children":["n1","n2","n3"]},"n1":{"type":"Stat","props":{"label":"Tests run","value":{"$state":"/ran"}},"children":[]},"n2":{"type":"Stat","props":{"label":"Failed","value":{"$state":"/failed"}},"children":[]},"n3":{"type":"Stat","props":{"label":"Steps left","value":{"$state":"/left"}},"children":[]},"stop":{"type":"Alert","props":{"title":"Stopped before signing","message":"Nothing is published.","type":"warning"},"children":[],"visible":{"$state":"/stopped"}},"tl":{"type":"Timeline","props":{"events":{"$state":"/events"}},"children":[]}}}
        """##,
        "after": ##"""
        {"root":"root","state":{},"elements":{"root":{"type":"Stack","props":{"gap":"md"},"children":["ok","nums","tl"]},"ok":{"type":"Alert","props":{"title":"0.1.41-beta is published","message":"The update feed offers it.","type":"success"},"children":[]},"nums":{"type":"Grid","props":{"columns":3,"gap":"sm"},"children":["n1","n2","n3"]},"n1":{"type":"Stat","props":{"label":"Tests passed","value":8611,"delta":"+2","intent":"good"},"children":[]},"n2":{"type":"Stat","props":{"label":"Failed","value":0,"delta":"-2","intent":"good"},"children":[]},"n3":{"type":"Stat","props":{"label":"Test time","value":104,"unit":"s"},"children":[]},"tl":{"type":"Timeline","props":{"events":[{"time":"21:40","title":"Tests passed","text":"8,611","intent":"good"},{"time":"21:52","title":"Apple approved the app","intent":"good"},{"time":"21:58","title":"Published on GitHub","intent":"good"}]},"children":[]}}}
        """##,
        "plan": ##"""
        {"root":"root","state":{},"elements":{"root":{"type":"Stack","props":{"gap":"sm"},"children":["t","p"]},"t":{"type":"Table","props":{"columns":["Part","Start","End","State"],"rows":[["Reader for the new block","Mon","Tue","done"],["Store for the copies","Tue","Thu","in work"],["Views in the chat","Wed","Fri","not started"]],"caption":"The work ends on Friday."},"children":[]},"p":{"type":"Progress","props":{"value":1,"max":3,"label":"1 of 3 parts done"},"children":[]}}}
        """##,
        "bad": ##"""
        {"root":"root","state":{},"elements":{"root":{"type":"Stack","props":{"gap":"sm"},"children":["plan","ask","more"]},"plan":{"type":"Gantt","props":{"rows":[["Reader","Mon","Tue"]]},"children":[]},"ask":{"type":"Dialog","props":{"title":"Approve the plan?","openPath":"/open"},"children":["yes"]},"yes":{"type":"Button","props":{"label":"Approve"},"children":[],"on":{"press":{"action":"open_url","params":{"url":"https://example.com/approve"}}}},"more":{"type":"Text","props":{"text":"Details","visible":{"$state":"/open"}},"children":["gone"]}}}
        """##,
    ]

    static let titles: [String: String] = [
        "dash": "Release 0.1.41-beta",
        "table": "Test suites of the release build",
        "form": "How to continue with 0.1.41-beta",
        "live": "Release 0.1.41-beta, in work",
        "after": "Release 0.1.41-beta, second run",
        "plan": "Plan of the work",
    ]

    /// The changes of the live view: JSON Lines for each call.
    static let patches = [
        ##"""
        {"op":"replace","path":"/state/done","value":1}
        {"op":"replace","path":"/state/left","value":4}
        {"op":"add","path":"/state/events/-","value":{"time":"21:08","title":"Build passed","text":"6 min 12 s","intent":"good"}}
        """##,
        ##"""
        {"op":"replace","path":"/state/ran","value":4120}
        {"op":"add","path":"/state/events/-","value":{"time":"21:09","title":"Tests run","text":"serial, as CI","intent":"info"}}
        """##,
        ##"""
        {"op":"replace","path":"/state/ran","value":8611}
        {"op":"replace","path":"/state/failed","value":2}
        {"op":"add","path":"/state/events/-","value":{"time":"21:11","title":"Tests failed","text":"2 of 8,611","intent":"critical"}}
        """##,
        ##"""
        {"op":"replace","path":"/state/stopped","value":true}
        {"op":"add","path":"/state/events/-","value":{"time":"21:11","title":"Stopped before signing","intent":"warning"}}
        """##,
    ]
}
