#!/usr/bin/env python3
"""Seed demo data into the TingShu (听屿) iOS app container for README screenshots.

Usage: python3 scripts/seed-demo-data.py "<simctl get_app_container ... data>"

Writes plain JSON into Application Support/TingShu (same schema the app persists)
and a fresh BookChapterCache file under Library/Caches/TingShu/chapters.
No network or audio files needed: the shelf renders the app's own vector covers.
"""
import hashlib
import json
import os
import sys
import time

SRC_ID = "s1"
SRC_NAME = "家庭 NAS · 有声书库"
NOW_MS = int(time.time() * 1000)


def md5_hex(s: str) -> str:
    return hashlib.md5(s.encode("utf-8")).hexdigest()


def chapter_items(book_id: str, dir_id: str, dir_path: str, count: int):
    themes = [
        "科学边界", "疯狂年代", "红岸之一", "三体游戏", "射手与农场主",
        "宇宙闪烁", "三体问题", "红岸之二", "幽灵信号", "地球三体组织",
        "智子", "古筝行动", "面壁者", "破壁人", "黑暗森林", "水滴",
        "毁灭你，与你何干", "歌者", "二向箔", "时间的尽头",
    ]
    items = []
    for i in range(1, count + 1):
        theme = themes[(i - 1) % len(themes)]
        item_id = f"{dir_id}-m{i:03d}"
        items.append({
            "id": item_id,
            "name": f"{i:03d} {theme}.mp3",
            "dir": False,
            "path": f"{dir_path}/{i:03d} {theme}.mp3",
            "size": 18_000_000 + (i * 37_123) % 9_000_000,
            "mtime": NOW_MS - i * 86_400_000,
            "ext": "mp3",
        })
    return items


def main(container: str):
    support = os.path.join(container, "Library", "Application Support", "TingShu")
    caches = os.path.join(container, "Library", "Caches", "TingShu", "chapters")
    os.makedirs(support, exist_ok=True)
    os.makedirs(caches, exist_ok=True)

    def dump(name, obj):
        with open(os.path.join(support, name), "w", encoding="utf-8") as f:
            json.dump(obj, f, ensure_ascii=False)

    books_meta = [
        ("三体", "刘慈欣", "地球往事三部曲第一部。红岸基地的一次偶然发射，让人类文明与三体文明开始了四百年的纠缠。", 120),
        ("活着", "余华", "福贵的一生，在时代的洪流里接连失去至亲，却依然平静地活着。", 36),
        ("平凡的世界", "路遥", "黄土高原上，孙少安与孙少平兄弟在平凡岁月里不甘平凡的奋斗。", 110),
        ("围城", "钱锺书", "婚姻是一座围城，城外的人想进去，城里的人想出来。", 64),
        ("额尔古纳河右岸", "迟子建", "鄂温克族最后一位酋长的女人，讲述一个民族百年的迁徙与守望。", 96),
        ("明朝那些事儿", "当年明月", "以幽默笔法写尽大明三百年兴亡与人物命运。", 168),
        ("四世同堂", "老舍", "小羊圈胡同里祁家四代人的命运，映照沦陷北平的众生相。", 112),
        ("边城", "沈从文", "湘西茶峒，渡船少女翠翠与傩送之间朦胧而怅惘的爱情。", 24),
        ("白鹿原", "陈忠实", "渭河平原上白鹿两姓家族的恩怨纠葛与半个世纪的沧桑。", 80),
    ]

    books = []
    for i, (title, author, desc, count) in enumerate(books_meta, start=1):
        dir_id = f"d{i}"
        dir_path = f"/有声书/{title}"
        book = {
            "id": f"{SRC_ID}|{dir_id}",
            "sourceId": SRC_ID,
            "rootId": "lr-demo",
            "dirId": dir_id,
            "dirPath": dir_path,
            "folderName": f"{title}（全集）",
            "title": title,
            "author": author,
            "narrator": "",
            "desc": desc,
            "coverURL": "",
            "coverSource": "vector",
            "trackCount": count,
            "totalSize": count * 21_000_000,
            "discoveredAt": NOW_MS - 86_400_000 * 3,
            "scrapedAt": NOW_MS - 86_400_000,
            "coverLocked": False,
        }
        books.append(book)

    dump("sources.json", [{
        "id": SRC_ID,
        "type": "webdav",
        "name": SRC_NAME,
        "base": "http://192.168.1.145:5244/dav",
        "user": "reader",
    }])
    dump("books.json", books)
    dump("library_roots.json", [{
        "id": "lr-demo",
        "sourceId": SRC_ID,
        "dirId": "d0",
        "dirPath": "/有声书",
        "displayName": "NAS 有声书库",
        "maxDepth": 3,
        "lastScannedAt": NOW_MS,
    }])
    dump("meta.json", {})
    dump("ab.json", {})
    dump("bookmarks.json", [])
    dump("settings.json", {"speed": 1.25, "loop": "list", "stepBack": 15, "stepForward": 30})

    # 《三体》队列 + 章节缓存（chapterCache 标记为新鲜，详情页直接秒开）
    santi_items = chapter_items(f"{SRC_ID}|d1", "d1", "/有声书/三体", 120)
    dump("queue.json", {
        "srcId": SRC_ID,
        "folder": "三体",
        "idx": 2,
        "dirId": "d1",
        "dirPath": "/有声书/三体",
        "items": santi_items,
    })
    with open(os.path.join(caches, md5_hex(f"{SRC_ID}|d1")[:16] + ".json"), "w", encoding="utf-8") as f:
        json.dump({
            "bookId": f"{SRC_ID}|d1",
            "items": santi_items,
            "cachedAt": NOW_MS + 3600_000,
        }, f, ensure_ascii=False)

    # 进度：三体已听完前 2 集，第 3 集听到 22:25 / 39:40
    pos = {}
    for idx in (1, 2):
        item_id = f"d1-m{idx:03d}"
        pos[f"{SRC_ID}|{item_id}"] = {"t": 2350.0, "d": 2360.0, "at": NOW_MS - 3_600_000 * (4 - idx), "finished": True}
    pos[f"{SRC_ID}|d1-m003"] = {"t": 1345.0, "d": 2380.0, "at": NOW_MS - 600_000}
    # 另外两本带一点收听进度（书架进度条）
    pos[f"{SRC_ID}|d2-m005"] = {"t": 820.0, "d": 2050.0, "at": NOW_MS - 86_400_000}
    pos[f"{SRC_ID}|d6-m012"] = {"t": 1490.0, "d": 2100.0, "at": NOW_MS - 172_800_000}
    dump("pos.json", pos)

    # 最近播放（最新的是《三体》第 3 集）
    dump("recent.json", [
        {
            "key": f"{SRC_ID}|d1-m003",
            "name": santi_items[2]["name"],
            "id": "d1-m003",
            "path": santi_items[2]["path"],
            "srcId": SRC_ID,
            "srcName": SRC_NAME,
            "folder": "三体",
            "dirId": "d1",
            "dirPath": "/有声书/三体",
            "at": NOW_MS - 600_000,
        },
        {
            "key": f"{SRC_ID}|d2-m005",
            "name": "005 苦难的童年.mp3",
            "id": "d2-m005",
            "path": "/有声书/活着/005 苦难的童年.mp3",
            "srcId": SRC_ID,
            "srcName": SRC_NAME,
            "folder": "活着",
            "dirId": "d2",
            "dirPath": "/有声书/活着",
            "at": NOW_MS - 86_400_000,
        },
        {
            "key": f"{SRC_ID}|d6-m012",
            "name": "012 胡惟庸案.mp3",
            "id": "d6-m012",
            "path": "/有声书/明朝那些事儿/012 胡惟庸案.mp3",
            "srcId": SRC_ID,
            "srcName": SRC_NAME,
            "folder": "明朝那些事儿",
            "dirId": "d6",
            "dirPath": "/有声书/明朝那些事儿",
            "at": NOW_MS - 172_800_000,
        },
    ])
    print("seeded demo data into", support)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: seed-demo-data.py <app data container>")
    main(sys.argv[1])
