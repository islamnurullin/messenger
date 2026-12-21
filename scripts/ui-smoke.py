"""Сквозной прогон веб-клиента через Chrome DevTools Protocol.

Проверяет все страницы под демо-аккаунтом и снимает скриншоты для README.
Каждая проверка — это утверждение о том, что видит пользователь, а не о том,
что вернул API: смысл в том, чтобы поймать расхождение между ними.

Запуск. Скрипт не поднимает браузер сам — Chrome должен уже слушать отладочный
порт. На Windows:

    & "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe" `
      --headless=new --remote-debugging-port=9222 `
      --user-data-dir=.tmp\\chrome-profile

    .\\backend\\.venv\\Scripts\\python.exe scripts\\ui-smoke.py

Нужен поднятый бэкенд (8000), веб-клиент (5173) и демо-данные
(``python manage.py seed_demo --reset``): скрипт входит как ``islam``.
"""

from __future__ import annotations

import base64
import json
import sys
import time
import urllib.request
import uuid
from pathlib import Path

from websocket import create_connection

BASE = "http://127.0.0.1:5173"
API = "http://127.0.0.1:8000"
# Путь считается от файла, а не от текущего каталога: скрипт запускают и из
# корня, и из scripts/, а скриншоты всегда должны лечь в docs/images.
OUT = Path(__file__).resolve().parent.parent / "docs" / "images"

USER = "islam"
PASSWORD = "demo12345"


def devtools(path: str):
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    req = urllib.request.Request("http://127.0.0.1:9222" + path, method="PUT")
    with opener.open(req, timeout=10) as r:
        return json.load(r)


ws = create_connection(devtools("/json/new")["webSocketDebuggerUrl"], timeout=30)
counter = 0


def send(method, **params):
    global counter
    counter += 1
    ws.send(json.dumps({"id": counter, "method": method, "params": params}))
    while True:
        msg = json.loads(ws.recv())
        if msg.get("id") == counter:
            if "error" in msg:
                raise RuntimeError(msg["error"])
            return msg.get("result", {})


def js(expr):
    r = send("Runtime.evaluate", expression=expr, returnByValue=True, awaitPromise=True)
    res = r.get("result", {})
    if res.get("subtype") == "error":
        raise RuntimeError(res.get("description"))
    return res.get("value")


def goto(url, settle=2.0):
    send("Page.navigate", url=url)
    for _ in range(200):
        try:
            if js("document.readyState") == "complete":
                break
        except Exception:
            pass
        time.sleep(0.1)
    time.sleep(settle)


def shot(name):
    data = send("Page.captureScreenshot", format="png")["data"]
    (OUT / name).write_bytes(base64.b64decode(data))
    size = (OUT / name).stat().st_size
    print(f"  скриншот {name} ({size // 1024} КБ)")


def wait_for(expr, timeout=15.0, label=""):
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            if js(expr):
                return True
        except Exception:
            pass
        time.sleep(0.2)
    raise AssertionError(f"не дождались: {label or expr}")


results: list[tuple[str, bool, str]] = []


def check(name, condition, detail=""):
    results.append((name, bool(condition), detail))
    print(("  OK  " if condition else "  FAIL") + f" {name} {detail}")


def api_login(username: str, password: str) -> dict:
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    req = urllib.request.Request(
        API + "/api/auth/login",
        data=json.dumps({"username": username, "password": password}).encode(),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with opener.open(req, timeout=15) as r:
        return json.load(r)


def api_get(path: str, token: str):
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    req = urllib.request.Request(
        API + path, headers={"Authorization": f"Bearer {token}"}, method="GET"
    )
    with opener.open(req, timeout=15) as r:
        return json.load(r)


def api_post(path: str, token: str, payload: dict):
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    req = urllib.request.Request(
        API + path,
        data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json", "Authorization": f"Bearer {token}"},
        method="POST",
    )
    with opener.open(req, timeout=15) as r:
        return r.status, json.load(r)


def set_tokens(access: str, refresh: str) -> None:
    js(
        f"""
        (() => {{
          localStorage.setItem('messenger.access', {json.dumps(access)});
          localStorage.setItem('messenger.refresh', {json.dumps(refresh)});
          return 1;
        }})()
        """
    )


send("Page.enable")
send("Runtime.enable")
send("Emulation.setDeviceMetricsOverride", width=1280, height=860, deviceScaleFactor=1, mobile=False)

# --- 1. страницы без входа ---------------------------------------------------
print("1. страницы без входа")
goto(BASE + "/login")
js("localStorage.clear(); 1")
goto(BASE + "/login")
goto(BASE + "/login")
wait_for("document.querySelectorAll('input').length >= 2", label="форма входа")
check("страница входа открылась", True)
shot("login.png")

goto(BASE + "/register")
# Ожидание обязательно: Svelte рисует форму после гидратации, а без него
# проверка срабатывает на пустом каркасе и «падает» на живой странице.
wait_for("document.body.innerText.includes('Регистрация')", label="форма регистрации")
wait_for("document.querySelectorAll('input').length >= 4", label="поля регистрации")
check("страница регистрации открылась", True)
shot("register.png")

# Вошедшего не должно пускать обратно на /login.
goto(BASE + "/chats")
token = api_login(USER, PASSWORD)
set_tokens(token["access"], token["refresh"])
goto(BASE + "/login")
check("вошедшего уводит с /login", "/login" not in js("location.pathname"), js("location.pathname"))

# --- 2. список чатов --------------------------------------------------------
print("2. список чатов")
goto(BASE + "/chats", settle=2.5)
wait_for("document.querySelectorAll('.list a').length >= 1", label="список чатов")
titles = js("[...document.querySelectorAll('.list a .title')].map(n => n.textContent.trim())")
check("чаты отрисованы", len(titles) >= 3, f"найдено {len(titles)}: {titles}")
check("есть непрочитанные", js("document.querySelectorAll('.badge').length") >= 1)
shot("chats.png")

# --- 3. страница чата -------------------------------------------------------
print("3. страница чата")
chats = api_get("/api/chats", token["access"])
# Список чатов отдаётся голым массивом, а не страницей с results: он не
# пагинируется — чатов у пользователя десятки, а не тысячи.
items = chats["results"] if isinstance(chats, dict) else chats
direct = next(c for c in items if c["type"] == "direct")
chat_id = direct["id"]
print(f"   личный чат id={chat_id}")

goto(f"{BASE}/chats/{chat_id}", settle=2.5)
wait_for("document.querySelector('textarea') !== null", label="поле ввода")
count = js("document.querySelectorAll('.message').length")
check("лента отрисована", count >= 5, f"сообщений: {count}")
try:
    wait_for(
        "document.body.innerText.includes('нет связи') === false",
        timeout=15.0,
        label="индикатор связи исчез",
    )
    check("websocket подключён", True)
except AssertionError as exc:
    check("websocket подключён", False, str(exc))

check("есть разделитель дня", js("document.querySelectorAll('.day').length") >= 1)

# Скриншот снимается до отправки тестовых сообщений: в README должен быть
# живой диалог, а не лента с «[прогон] проверка отправки» посередине.
shot("chat.png")

# --- 4. отправка ------------------------------------------------------------
print("4. отправка сообщения")
# Метка [прогон] нужна, чтобы seed_demo мог убрать следы проверки: удалять по
# точному тексту пришлось бы дописывать список после каждой новой проверки.
RUN_TAG = "[прогон]"
TEXT = f"{RUN_TAG} проверка отправки"
js(
    f"""
    (() => {{
      const ta = document.querySelector('textarea');
      ta.focus();
      const setter = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set;
      setter.call(ta, {json.dumps(TEXT)});
      ta.dispatchEvent(new Event('input', {{bubbles: true}}));
      return ta.value;
    }})()
    """
)
time.sleep(0.4)
js("document.querySelector('form.composer button[type=submit]').click()")
try:
    wait_for("document.querySelector('textarea').value === ''", label="поле очистилось")
    check("поле очищено после отправки", True)
except AssertionError as exc:
    check("поле очищено после отправки", False, str(exc))
check("сообщение появилось в ленте", js(f"document.body.innerText.includes({json.dumps(TEXT)})"))

# --- 5. доставка второму пользователю --------------------------------------
print("5. доставка второму пользователю")
other = api_login("alex", PASSWORD)
REPLY = f"{RUN_TAG} ответ из другого аккаунта"
api_post(
    f"/api/chats/{chat_id}/messages",
    other["access"],
    # client_msg_id обязателен: иначе повтор после обрыва связи создаёт дубль.
    {"body": REPLY, "client_msg_id": str(uuid.uuid4())},
)
time.sleep(2.0)
check("сообщение пришло без перезагрузки", js(f"document.body.innerText.includes({json.dumps(REPLY)})"))

# --- 6. порядок и подгрузка истории ----------------------------------------
print("6. порядок сообщений")
order = js("[...document.querySelectorAll('.message .text')].map(n => n.textContent.trim())")
check("новые сообщения внизу", order[-1] == REPLY and order[-2] == TEXT, f"хвост: {order[-2:]}")

js("document.querySelector('.load-more')?.click()")
time.sleep(1.5)
check("подгрузка истории не сломала ленту", js("document.querySelectorAll('.message').length") >= len(order))

# --- 7. профиль и статус ----------------------------------------------------
print("7. профиль")
goto(BASE + "/profile", settle=2.0)
check("профиль открылся", "islam" in js("document.body.innerText").lower())
shot("profile.png")

print("8. статус системы")
goto(BASE + "/status", settle=2.0)
# Таблица появляется только после ответа GET /api/health, поэтому ждём строку,
# а не снимаем текст сразу: иначе проверка гоняется с сетью и падает зря.
wait_for(
    "document.body.innerText.toLowerCase().includes('postgres')"
    " || document.body.innerText.toLowerCase().includes('database')",
    timeout=20.0,
    label="таблица зависимостей",
)
body = js("document.body.innerText")
check("статус открылся", True)
check("нет красных ошибок", "ошибка" not in body.lower() or "нет ошибок" in body.lower())
shot("status.png")

print("9. главная")
goto(BASE + "/", settle=2.0)
shot("home.png")

# --- итог -------------------------------------------------------------------
print("\nИтог:")
failed = [r for r in results if not r[1]]
for name, ok, detail in results:
    print(("  OK  " if ok else "  FAIL") + f" {name} {detail}")
print(f"\nвсего {len(results)}, провалов {len(failed)}")
ws.close()
sys.exit(1 if failed else 0)

