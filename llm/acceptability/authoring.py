"""Authored pilot families. Template labels are synthetic, never human gold."""


def families():
    result = []

    def add(name, language, split, rationale, pairs=None, positives=None, context=""):
        result.append({"group": "authored:" + name, "language": language, "split": split,
                       "category": name, "context": context, "rationale": rationale,
                       "pairs": pairs or [], "positives": positives or []})

    def zh(name, split, good, bad, slots, rationale):
        add("zh-" + name, "zh-Hans", split, rationale,
            [(good.format(*slot), bad.format(*slot)) for slot in slots])

    zh("file-homophone", "train", "请{0}这个文件。", "请{0}这个文见。",
       [(v,) for v in ("打开", "保存", "关闭", "备份", "删除", "下载", "上传", "重命名")],
       "In an ordinary file operation, 文见 is a misspelling of 文件; no named-entity reading is supplied.")
    zh("address-homophone", "train", "请填写{0}地址。", "请填写{0}地质。",
       [(v,) for v in ("收货", "送货", "退货", "联系", "通信", "邮寄", "办公", "家庭")],
       "An address-entry instruction calls for 地址; 地质 does not form the intended ordinary address noun phrase.")
    zh("measure-repetition", "train", "我买了三本{0}。", "我买了三本本{0}。",
       [(v,) for v in ("小说", "字典", "教材", "画册", "杂志", "食谱", "日记本", "参考书")],
       "The counted book phrase contains an extra classifier 本; ordinary noun readings only.")
    zh("ba-aspect-order", "train", "他把{0}{1}了。", "他把{0}了{1}。",
       [("门", "关上"), ("窗户", "打开"), ("电脑", "关闭"), ("文件", "保存"),
        ("作业", "做完"), ("房间", "打扫"), ("衣服", "洗干净"), ("消息", "发出")],
       "The perfective 了 is incorrectly placed before the verb in a 把 clause.")
    zh("progressive-linker", "train", "我正在{0}。", "我正在的{0}。",
       [(v,) for v in ("整理资料", "准备晚饭", "清理房间", "阅读小说", "检查设备", "讨论方案", "修理自行车", "练习书法")],
       "的 cannot link 正在 directly to the following verbal predicate in this complete clause.")
    zh("ba-bei-collision", "train", "我已经把{0}{1}好了。", "我已经把{0}被{1}好了。",
       [("资料", "整理"), ("文件", "保存"), ("饭菜", "准备"), ("机器", "修理"),
        ("行李", "收拾"), ("表格", "填写"), ("照片", "打印"), ("座位", "安排")],
       "The affected object is incorrectly introduced by both 把 and 被.")
    zh("orthographic-correct", "train", "请检查{0}是否正确。", "请检查{0}是否正却。",
       [(v,) for v in ("密码", "时间", "日期", "格式", "参数", "签名", "配置", "编号")],
       "正却 is a homophonic misspelling of 正确 in the predicate.")
    zh("finish-homophone", "train", "请在下班前{0}做完。", "请在下班前{0}昨晚。",
       [(v,) for v in ("把报告", "把表格", "把作业", "把测试", "把计划", "把清单", "把设计", "把练习")],
       "The complete request requires the completion predicate 做完; 昨晚 cannot fill that predicate.")
    zh("direction-preposition", "validation", "他从{0}走到了{1}。", "他从{0}走到了从{1}。",
       [("学校", "车站"), ("楼下", "门口"), ("公园", "桥边"), ("家里", "商店"),
        ("广场", "码头"), ("厨房", "客厅"), ("书店", "路口"), ("宿舍", "食堂")],
       "A source preposition 从 is incorrectly inserted after destination marker 到了.")
    zh("question-particle-order", "validation", "你{0}了吗？", "你{0}吗了？",
       [(v,) for v in ("吃饭", "洗手", "买票", "订房", "出门", "报名", "付款", "签字")],
       "The clause-final question particle 吗 and aspect 了 have been reversed.")
    zh("contrast-linker", "test", "这不是{0}，而是{1}。", "这不而是{0}，是{1}。",
       [("水杯", "花瓶"), ("钥匙", "玩具"), ("报纸", "杂志"), ("教室", "会议室"),
        ("地图", "海报"), ("收据", "发票"), ("入口", "出口"), ("桌子", "柜子")],
       "不是…而是… is corrupted into 不而是…是…, rather than an alternative factual assertion.")
    zh("human-classifier", "test", "门口有三位{0}。", "门口有三本{0}。",
       [(v,) for v in ("医生", "老师", "司机", "护士", "工人", "乘客", "同事", "学生")],
       "The book classifier 本 is incompatible with these ordinary human referents.")

    # English/mixed variants of one syntax family share a group and split.
    nouns = ["report", "page", "file", "log", "directory", "document", "queue", "snapshot"]
    mixed = ["中文报告", "登录页面", "配置文件", "测试日志", "缓存目录", "接口文档", "请求队列", "数据快照"]
    verbs = [("open", "opens", "opening"), ("check", "checks", "checking"),
             ("save", "saves", "saving"), ("review", "reviews", "reviewing"),
             ("update", "updates", "updating"), ("remove", "removes", "removing"),
             ("find", "finds", "finding"), ("copy", "copies", "copying")]

    def english(name, split, rationale, maker):
        for language, objects in (("en", nouns), ("mixed", mixed)):
            pairs = [maker(i, noun) for i, noun in enumerate(objects)]
            add("syntax-" + name, language, split, rationale, pairs)

    english("modal-base", "train", "A modal takes a bare infinitive, not a third-person singular verb.",
            lambda i, n: (f"I can {verbs[i][0]} the {n}.", f"I can {verbs[i][1]} the {n}."))
    english("singular-agreement", "train", "A singular subject takes is, not are, in neutral written English.",
            lambda i, n: (f"The {n} is ready.", f"The {n} are ready."))
    english("demonstrative-number", "train", "This cannot determine these explicitly plural nouns.",
            lambda i, n: (f"These {n}s are useful.", f"This {n}s are useful.") if n != "directory" else
            ("These directories are useful.", "This directories are useful."))
    # Chinese nouns do not take English plural -s: use an English plural head in mixed examples.
    for family in result:
        if family["group"] == "authored:syntax-demonstrative-number" and family["language"] == "mixed":
            family["pairs"] = [(f"These {n} files are useful.", f"This {n} files are useful.") for n in mixed]
    english("did-base", "train", "Past-tense did already carries tense; the following verb must be bare.",
            lambda i, n: (f"Did you {verbs[i][0]} the {n}?",
                          f"Did you {('opened','checked','saved','reviewed','updated','removed','found','copied')[i]} the {n}?"))
    english("infinitive-base", "train", "Infinitival to is followed by a bare verb here, not a gerund.",
            lambda i, n: (f"I want to {verbs[i][0]} the {n}.", f"I want to {verbs[i][2]} the {n}."))
    english("preposition-gerund", "train", "The inserted infinitival to is incompatible with good at in these clauses.",
            lambda i, n: (f"She is good at {verbs[i][2]} the {n}.", f"She is good at to {verbs[i][0]} the {n}."))
    english("perfect-participle", "train", "Perfect has requires a participle rather than these bare verbs.",
            lambda i, n: (f"She has already {('opened','checked','saved','reviewed','updated','removed','found','copied')[i]} the {n}.",
                          f"She has already {verbs[i][0]} the {n}."))
    english("progressive-ing", "train", "Progressive are requires the -ing form rather than a bare lexical verb.",
            lambda i, n: (f"They are {verbs[i][2]} the {n}.", f"They are {verbs[i][0]} the {n}."))
    english("double-comparative", "validation", "More is incorrectly stacked with an already inflected comparative.",
            lambda i, n: (f"This {n} is shorter than that one.", f"This {n} is more shorter than that one."))
    english("count-noun-number", "validation", "These counted noun phrases require a plural English head.",
            lambda i, n: (f"There are three {n} files here.", f"There are three {n} file here."))
    english("embedded-question", "test", "An embedded declarative question uses subject-before-verb order in neutral written English.",
            lambda i, n: (f"I know where the {n} is.", f"I know where is the {n}."))
    english("object-pronoun", "test", "The object of to is me, not nominative I.",
            lambda i, n: (f"This {n} belongs to me.", f"This {n} belongs to I."))

    controls = {
        "zh-Hans": {
            "train": ["明天下午", "我觉得这个", "收到，谢谢", "哈哈哈哈哈哈", "嗯嗯，知道了", "张若楠", "澹台明远", "司马青岚", "我想买苹果。", "我想卖苹果。", "这首诗的云朵会唱歌。", "还没想好"],
            "validation": ["诸葛清和", "欧阳知夏", "今天就到这里", "等我一下", "辛苦啦", "后面再说", "东边那座桥", "有空聊聊", "谢谢提醒", "还在路上", "这个可以有", "不急，慢慢来"],
            "test": ["令狐听澜", "夏侯云舒", "晚点联系", "路上小心", "下周三上午", "嗯，差不多", "哈哈，确实", "改天一起去", "刚刚看到消息", "暂时先这样", "没关系的", "那就说定了"]},
        "en": {
            "train": ["Tomorrow afternoon", "I think this", "OK, thanks", "haha, fair enough", "On my way", "Aoife O'Connell", "Siobhan MacLeod", "Niamh Gallagher", "I want to buy apples.", "I want to sell apples.", "The clouds sing in this poem.", "Not sure yet"],
            "validation": ["Saoirse Murphy", "Rhys Llewellyn", "Talk to you later", "Give me a minute", "Much appreciated", "Maybe next week", "The bridge on the left", "Sounds good to me", "Thanks for the heads-up", "Still on the train", "Why not?", "No rush"],
            "test": ["Caoimhe Brennan", "Tadhg O'Sullivan", "Catch you later", "Take care", "Next Wednesday morning", "Yeah, pretty much", "Haha, exactly", "Let's go another day", "Just saw your message", "Fine for now", "No worries", "It's a deal"]},
        "mixed": {
            "train": ["修复 API 超时", "检查 JSON 格式", "清理 Redis 缓存", "把 user_id 改成可选字段", "更新 README", "这个 PR 还没合并", "重试 HTTP 429 请求", "把 timeout_ms 设为零", "今天用 Swift 写界面", "这个 bug 有点奇怪", "先看一下 stack trace", "这段 SQL 可以再优化"],
            "validation": ["调整 max_tokens 参数", "重新运行 cargo test", "检查 UTF-16 偏移", "这个 UUID 不匹配", "换成 async 函数", "先提交一个 draft", "修一下 CI 配置", "保留原来的 API key", "只改 debug 模式", "请查看 error.log", "导出 JSONL 文件", "修复 cache_key 冲突"],
            "test": ["给 make_request 加个注释", "这条 URL 打不开", "重建 SQLite 索引", "这个 struct 可以复用", "先执行 git diff", "更新 OAuth 回调地址", "检查 Content-Type", "等一下 deploy 结果", "优化 p99 延迟", "这个 emoji 显示正常", "把 retry_count 清零", "看看 WebSocket 状态"]}}
    for language, splits in controls.items():
        for split, texts in splits.items():
            add(f"controls-{language}-{split}", language, split,
                "Accept ordinary fragments, informal punctuation/casing, names, identifiers and code switching; no frequency or truth judgment.",
                positives=texts)
    return result
