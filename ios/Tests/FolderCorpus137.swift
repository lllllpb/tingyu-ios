import Foundation

/// 137 夸克 `/音书/有声/` 真实目录盘点（58 父目录 + 214 子目录 = 272 个目录名）。
/// 仅存目录名与音频格式剖面，供表驱动解析覆盖率 / 结构归并 / 负样本不误并测试使用。
struct FolderCorpus137Sub: Equatable, Sendable {
    let name: String
    let audioFormat: String
    let nestedAudio: Bool
    let hasNonAudioFile: Bool
}

struct FolderCorpus137Book: Equatable, Sendable {
    let name: String
    let directAudioFormat: String
    let subs: [FolderCorpus137Sub]
}

enum FolderCorpus137 {
    static let totalNameCount = 272
    static let negativeNames: [String] = [
        "豆豆长篇三部曲丨背叛、天幕红尘、遥远的救世主",
        "圣斗士星矢(合集)",
        "盗墓笔记 青雪版 8部全+沙海+藏海花+特别篇 128k+320k高清珍藏版+WMA格式+在线听",
        "希蕊电台全集",
    ]

    static let books: [FolderCorpus137Book] = [
        FolderCorpus137Book(name: "魔道祖师｜猫耳FM出品｜北斗企鹅工作室", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "第3季", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第1季", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第2季", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "猎罪者（付费版）丨紫襟", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "猎罪者丨001-400丨", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "猎罪者丨401-835丨完", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "藏地密码｜何马著｜紫襟演播", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "07第七部", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "02第二部", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "06第六部", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "10第十部", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "09第九部", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "03第三部", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "08第八部", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "04第四部", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "05第五部", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "01第一部", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "圣斗士星矢(合集)", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "圣斗士星矢：冥王哈迪斯 (2002)", audioFormat: "wma", nestedAudio: true, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "圣斗士星矢：冥王神话 (2009)", audioFormat: "wma", nestedAudio: true, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "圣斗士星矢：十二宫骑士 (2019)", audioFormat: "wma", nestedAudio: true, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "圣斗士星矢 (1986)", audioFormat: "wma", nestedAudio: true, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "圣斗士星矢：圣斗少女翔 (2018)", audioFormat: "wma", nestedAudio: true, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "圣斗士星矢：黄金魂 (2015)", audioFormat: "wma", nestedAudio: true, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "圣斗士星矢Ω (2012)", audioFormat: "wma", nestedAudio: true, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "明朝那些事儿有声书【转存即听】", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "17.《朱由检篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "03.《朱棣篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "14.《朱翊钧篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "07.《朱祁钰篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "02.《朱允炆篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "12.《朱厚熜篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "09.《朱见深篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "01.《朱元璋篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "05.《朱瞻基篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "13.《朱载垕篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "06.《朱祁镇篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "16.《朱由校篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "08.《朱祁镇复位篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "15.《朱常洛篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "11.《朱厚照篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "04.《朱高炽篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "10.《朱祐樘篇》", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "藏地密码｜何马著｜艾宝良播讲", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "251-509", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "001-250", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "[有声小说]赘婿【愤怒的香蕉著，剧舞吧雅居播讲】持续更新", directAudioFormat: "flv", subs: [
        ]),
        FolderCorpus137Book(name: "盗墓笔记｜南派三叔｜演播周建龙｜", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "盗墓笔记4之蛇沼鬼城(周建龙)[38回]", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "盗墓笔记8之大结局上(周建龙)[33回]", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "盗墓笔记8之大结局下(周建龙)[32回]", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "盗墓笔记7之邛笼石影(周建龙)[34回]", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "盗墓笔记3之云顶天宫(周建龙)[38回]", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "盗墓笔记6之阴山古楼(周建龙)[35回]", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "盗墓笔记5之谜海归巢(周建龙)[43回]", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "盗墓笔记2之秦岭神树(周建龙)[44回]", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "盗墓笔记1之七星鲁王宫(周建龙)[42回]", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "牧神记丨宅猪丨领先声创", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "0501-1000", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "0001-0500", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1001-1500", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1501-1713", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "康熙大帝｜二月河｜纪涵邦(1)", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "02惊风密雨", audioFormat: "wma", nestedAudio: true, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "04乱起萧墙", audioFormat: "wma", nestedAudio: true, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "03玉宇呈祥", audioFormat: "wma", nestedAudio: true, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "01夺宫初政", audioFormat: "wma", nestedAudio: true, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "剑来有声书1-7季", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "第2季", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: true),
            FolderCorpus137Sub(name: "第5季-少年向远方", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: true),
            FolderCorpus137Sub(name: "第3季", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: true),
            FolderCorpus137Sub(name: "第6季-绣虎挽天倾", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: true),
            FolderCorpus137Sub(name: "第7季-终局之战", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: true),
            FolderCorpus137Sub(name: "第1季", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: true),
            FolderCorpus137Sub(name: "花絮小剧场", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第4季-书简湖问心局", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "大明锦衣卫(锦衣镇山河)丨历史悬疑多人剧", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "大明锦衣卫丨181-360", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "大明锦衣卫丨001-180", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "大明锦衣卫丨361-441完", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "黑道悲情【1-2部】【作者：孔二狗】【周建龙播讲】(1)", directAudioFormat: "", subs: [
        ]),
        FolderCorpus137Book(name: "法相仙途（修仙巨作）", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "法相仙途｜301-600", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "法相仙途｜601-942完", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "法相仙途｜001-300", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "年餘慶 有声剧 全1479集", directAudioFormat: "m4a", subs: [
        ]),
        FolderCorpus137Book(name: "L龙族@沈念如&云天河播讲（多人剧）699", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "0500-0699（完）", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "0001-0499", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "斗罗大陆4终极斗罗", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "斗罗大陆4终极斗罗｜1201-1600", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "斗罗大陆4终极斗罗｜0001-0400", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "斗罗大陆4终极斗罗｜1601-1806完", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "斗罗大陆4终极斗罗｜0401-0800", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "斗罗大陆4终极斗罗｜0801-1200", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "酒神(阴阳冕)【作者：唐家三少 主播：紫月】", directAudioFormat: "", subs: [
        ]),
        FolderCorpus137Book(name: "麻衣神算子【作者：骑马钓鱼 主播：紫襟】", directAudioFormat: "", subs: [
        ]),
        FolderCorpus137Book(name: "诛仙-有声小说全集", directAudioFormat: "wma", subs: [
        ]),
        FolderCorpus137Book(name: "星辰变丨我吃西红柿丨喜道公子", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "星辰变丨201-400", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "星辰变丨401-526完", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "星辰变丨001-200", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "鬼吹灯有声读物", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "⑧鬼吹灯之巫峡棺山", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "②鬼吹灯之龙岭迷窟", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "《鬼吹灯1》系列合集（旁白：有声的紫襟）天下霸唱著，领衔多人有声剧", audioFormat: "mp3", nestedAudio: true, hasNonAudioFile: true),
            FolderCorpus137Sub(name: "①鬼吹灯之精绝古城", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "⑤鬼吹灯之黄皮子坟", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "④鬼吹灯之昆仑神宫", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "③鬼吹灯之云南虫谷", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "⑦鬼吹灯之怒晴湘西", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "⑥鬼吹灯之南海归墟", audioFormat: "mp3", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "民调局异闻录之勉传《两汉风云》丨小川说书", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "401-800", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "001-400", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "坏蛋是怎样炼成的｜六道｜演播家鑫", directAudioFormat: "wma", subs: [
        ]),
        FolderCorpus137Book(name: "卑鄙的圣人：曹操（文涛版）", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "第1部 001-056", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "茅山后裔1-6部【作者：大力金刚掌 主播：青雪】", directAudioFormat: "", subs: [
        ]),
        FolderCorpus137Book(name: "将夜｜玄幻文｜酸闲人田不辣播讲", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "将夜｜0801-1121完", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "将夜｜0001-0400", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "将夜｜0401-0800", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "余罪：我的刑侦笔记", directAudioFormat: "m4a", subs: [
        ]),
        FolderCorpus137Book(name: "官神丨何常在丨呵壁问天", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "官神｜上部-1227集", audioFormat: "wma", nestedAudio: true, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "官神｜下部-947集", audioFormat: "wma", nestedAudio: true, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "大主宰【作者：天蚕土豆 主播：原野】", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "大主宰（下部）", audioFormat: "", nestedAudio: false, hasNonAudioFile: true),
            FolderCorpus137Sub(name: "大主宰（上部）", audioFormat: "", nestedAudio: false, hasNonAudioFile: true),
        ]),
        FolderCorpus137Book(name: "《我的26岁女房客》著：超级大坦克科比 播：头陀渊 1013集完", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "801~1013完结", audioFormat: "m4a", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "401~800", audioFormat: "m4a", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1~400", audioFormat: "m4a", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "黄金瞳丨播讲-刘忙", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "黄金瞳丨201-400丨", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "黄金瞳丨601-813丨", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "黄金瞳丨401-600丨", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "黄金瞳丨001-200丨", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "斗罗大陆3龙王传说", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "斗罗大陆3龙王传说｜0501-1000", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "斗罗大陆3龙王传说｜1001-1500", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "斗罗大陆3龙王传说｜1501-1982完", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "斗罗大陆3龙王传说｜0001-0500", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "龙族（有声的紫襟）", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "206-417", audioFormat: "m4a", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "418-897", audioFormat: "m4a", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "001-205", audioFormat: "m4a", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "莽荒纪｜我吃西红柿｜流逝演播", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "莽荒纪 ｜401-500｜", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "莽荒纪｜101-200｜", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "莽荒纪 ｜801-结局｜", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "莽荒纪 ｜201-300｜", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "莽荒纪 ｜701-800｜", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "莽荒纪｜301-400｜", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "莽荒纪 ｜501-600｜", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "莽荒纪 ｜601-700｜", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "莽荒纪 ｜001-100｜", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "斗破苍穹【暮玖Ayla】（完本）", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "0001-0499", audioFormat: "m4a", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "0500-0999", audioFormat: "m4a", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1000-1190（完结）", audioFormat: "m4a", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "希蕊电台全集", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "希蕊电台", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "斗罗大陆2绝世唐门", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "斗罗大陆2绝世唐门｜0351-0700", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "斗罗大陆2绝世唐门｜0701-1020完", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "斗罗大陆2绝世唐门｜0001-0350", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "G 丨诡-秘-之-主丨8082 丨多人有声剧丨西方奇幻克苏鲁【52】", directAudioFormat: "wma", subs: [
            FolderCorpus137Sub(name: "1301-1400", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "701-800", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "201-300", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1801-1900", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "901-1000", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1701-1800", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "301-400", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "101-200", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "801-900", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "601-700", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1101-1200", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "2001-2059", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1-100", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1401-1500", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "501-600", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1001-1100", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1201-1300", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "401-500", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1901-2000", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1601-1700", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1501-1600", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "大主宰丨天蚕土豆丨原野", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "大主宰（下部）", audioFormat: "wma", nestedAudio: true, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "大主宰（上部）", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "鬼吹灯｜天下霸唱｜周建龙播讲", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "第3卷-云南虫谷", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第2卷-龙岭迷窟", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第4卷-昆仑神宫", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第5卷-黄皮子坟", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第7卷-怒晴湘西", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第6卷-南海归墟", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第8卷-巫峡棺山", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第1卷-精绝古城", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "最强兵王｜福海｜播讲北冥出品", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "最强兵王｜3001-3500", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "最强兵王｜2501-3000", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "最强兵王｜1501-2000", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "最强兵王｜3501-4039完", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "最强兵王｜0001-0500", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "最强兵王｜0501-1000", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "最强兵王｜2001-2500", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "最强兵王｜1001-1500", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "簪中录【作者：侧侧轻寒 主播：清灵】", directAudioFormat: "", subs: [
        ]),
        FolderCorpus137Book(name: "卑鄙的圣人：曹操", directAudioFormat: "", subs: [
        ]),
        FolderCorpus137Book(name: "陈二狗的妖孽人生2丨烽火戏诸侯丨我影随风.馨儿", directAudioFormat: "wma", subs: [
        ]),
        FolderCorpus137Book(name: "探龙丨紫襟演播", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "探龙 _ 奇门遁甲，玄术江湖（001-350）", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "探龙 _ 奇门遁甲，玄术江湖（351-728完）", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "罪全书（十宗罪系列）有声剧300篇+小说7册全收藏版", directAudioFormat: "m4a", subs: [
            FolderCorpus137Sub(name: "小说", audioFormat: "", nestedAudio: false, hasNonAudioFile: true),
        ]),
        FolderCorpus137Book(name: "《择天记》著：猫腻 播：梁小渔 1509集完", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "401~800", audioFormat: "m4a", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "801~1200", audioFormat: "m4a", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1201~1509end", audioFormat: "m4a", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1~400", audioFormat: "m4a", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "豆豆长篇三部曲丨背叛、天幕红尘、遥远的救世主", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "豆豆长篇三部曲：天幕红尘（全）曹东播讲", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "豆豆长篇三部曲：遥远的救世主(主播：夜玖 缺失第91集)", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "豆豆长篇三部曲：遥远的救世主[共25集缺失第11集]【播音：林希】", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "豆豆长篇三部曲：背叛", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "盘龙丨上译忠臣丨大灰狼", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "盘龙丨001-440丨", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "盘龙丨441-868丨完", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: true),
        ]),
        FolderCorpus137Book(name: "凡人修仙传仙界篇丨忘语丨大灰狼", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "第3卷 烛龙风云1", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第2卷 重回仙界", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第4卷 时空迷踪1", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第3卷 烛龙风云2", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第4卷 时空迷踪2", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第0卷 仙界篇外传", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第1卷 风起灵寰", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第5卷 大罗之争", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "第6卷 大道归一", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "阴间神探", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "阴间神探｜601-835｜", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "阴间神探｜001-300｜", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "阴间神探｜301-600｜", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "麻衣神算子丨骑马钓鱼丨紫襟播讲", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "0401-0800", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "0001-0400", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "0801-1115", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "封神演义丨凯叔", directAudioFormat: "wma", subs: [
            FolderCorpus137Sub(name: "暑假特辑。魔法斗科学【01-07】", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "大秦帝国完整版｜孙皓晖原著", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "大秦帝国｜0001-0300", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "大秦帝国｜0601-0971完", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "大秦帝国｜0301-0600", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "天命赊刀人丨困的睡不着丨紫襟", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "1501-2000", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "2001-2423完结", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "0500-0999", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "0001-0499", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "1000-1499", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "雍正皇帝｜周正龙演播｜", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "雍正皇帝｜播音周正龙｜001-050｜", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "雍正皇帝｜播音周正龙｜151-200｜", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "雍正皇帝｜播音周正龙｜201-262｜全集", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "雍正皇帝｜播音周正龙｜051-100｜", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "雍正皇帝｜播音周正龙｜101-150｜", audioFormat: "wma", nestedAudio: false, hasNonAudioFile: false),
        ]),
        FolderCorpus137Book(name: "盗墓笔记 青雪版 8部全+沙海+藏海花+特别篇 128k+320k高清珍藏版+WMA格式+在线听", directAudioFormat: "", subs: [
            FolderCorpus137Sub(name: "320k高清合集", audioFormat: "wma", nestedAudio: true, hasNonAudioFile: false),
            FolderCorpus137Sub(name: "128k高清合集", audioFormat: "wma", nestedAudio: true, hasNonAudioFile: false),
        ]),
    ]

    static var allNames: [String] {
        books.reduce(into: [String]()) { out, book in
            out.append(book.name)
            out.append(contentsOf: book.subs.map { $0.name })
        }
    }
}
