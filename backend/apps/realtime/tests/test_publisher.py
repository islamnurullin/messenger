"""Тесты публикации в Centrifugo.

Повод их написать конкретный. Пакетная публикация отправляла команды в форме
``{"method": "publish", "params": {...}}``, а Centrifugo 6 внутри ``commands``
ждёт ``{"publish": {...}}``. На неверной форме он отвечает 200 с «not found»
на каждую команду, а ``_ok`` смотрел только на корневой ``error`` — то есть
видел успех. Сообщения не доходили до подписчиков, и в логах было пусто.

Поэтому здесь проверяется не «вызвался ли httpx», а **форма запроса**:
тест падает, если команда снова уедет с ``method``/``params``, и если ответ
с ошибкой в ``replies`` снова будет принят за успех.
"""

from __future__ import annotations

import json
from unittest.mock import MagicMock, patch

import httpx
import pytest

from apps.realtime import publisher


def _response(payload: dict, status_code: int = 200) -> httpx.Response:
    return httpx.Response(
        status_code=status_code,
        content=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json"},
        request=httpx.Request("POST", "http://centrifugo/api"),
    )


def test_batch_uses_publish_object_not_method_pair():
    """Пакетный запрос: каждая команда — ``{"publish": {...}}``, без method/params."""
    client = MagicMock()
    client.post.return_value = _response({"replies": [{"publish": {"offset": 1}}, {}]})

    with patch.object(publisher, "_http", return_value=client):
        ok = publisher.publish_new_message(9, {"seq": 1, "body": "привет"}, [10, 11])

    assert ok is True
    _, kwargs = client.post.call_args
    commands = kwargs["json"]["commands"]

    assert len(commands) == 3, "канал чата + по событию на каждого участника"
    for command in commands:
        assert set(command) == {"publish"}, f"лишние ключи в команде: {command}"
        assert "method" not in command
        assert "params" not in command
        assert "channel" in command["publish"]
        assert "data" in command["publish"]


def test_single_publish_uses_root_api_endpoint():
    """Одно событие идёт в ``/api`` и в форме method/params — это другой ручка."""
    client = MagicMock()
    client.post.return_value = _response({"result": {"offset": 1}})

    with patch.object(publisher, "_http", return_value=client):
        ok = publisher.publish("chat:9", {"type": "message"})

    assert ok is True
    url, kwargs = client.post.call_args[0][0], client.post.call_args[1]
    assert url.endswith("/api"), "одиночная команда не должна идти в /api/batch"
    assert kwargs["json"]["method"] == "publish"
    assert kwargs["json"]["params"]["channel"] == "chat:9"


def test_batch_error_inside_replies_is_failure():
    """Ошибка внутри replies — это провал, хотя HTTP-код 200.

    Ровно этот случай молчал: Centrifugo отвечал 200 и «not found» на каждую
    команду, а публикация считалась успешной.
    """
    client = MagicMock()
    client.post.return_value = _response(
        {"replies": [{"error": {"code": 104, "message": "not found"}}]}
    )

    with patch.object(publisher, "_http", return_value=client):
        ok = publisher.publish_many(
            [("chat:9", {"a": 1}), ("user:10", {"b": 2})],
        )

    assert ok is False


def test_root_error_is_failure():
    client = MagicMock()
    client.post.return_value = _response({"error": {"code": 107, "message": "bad request"}})

    with patch.object(publisher, "_http", return_value=client):
        assert publisher.publish("chat:9", {"a": 1}) is False


def test_non_200_is_failure():
    client = MagicMock()
    client.post.return_value = _response({"result": {}}, status_code=502)

    with patch.object(publisher, "_http", return_value=client):
        assert publisher.publish("chat:9", {"a": 1}) is False


def test_network_error_does_not_raise():
    """Обрыв связи с Centrifugo не должен ронять отправку сообщения."""
    client = MagicMock()
    client.post.side_effect = httpx.ConnectError("нет соединения")

    with patch.object(publisher, "_http", return_value=client):
        assert publisher.publish("chat:9", {"a": 1}) is False


def test_empty_batch_makes_no_request():
    client = MagicMock()
    with patch.object(publisher, "_http", return_value=client):
        assert publisher.publish_many([]) is True
    client.post.assert_not_called()


@pytest.mark.parametrize(
    "user_ids, expected_commands",
    [([10], 2), ([10, 11, 12], 4)],
)
def test_one_command_per_channel_plus_chat(user_ids, expected_commands):
    client = MagicMock()
    client.post.return_value = _response(
        {"replies": [{"publish": {"offset": 1}}] * expected_commands}
    )

    with patch.object(publisher, "_http", return_value=client):
        publisher.publish_new_message(9, {"seq": 1, "body": "x"}, user_ids)

    commands = client.post.call_args[1]["json"]["commands"]
    assert len(commands) == expected_commands
    channels = [c["publish"]["channel"] for c in commands]
    assert channels[0] == "chat:9"
    assert channels[1:] == [f"user:{uid}" for uid in user_ids]


def test_chat_only_message_skips_batch():
    """Без участников остаётся одно событие — оно идёт в /api, а не в /api/batch.

    Не оптимизация ради оптимизации: пакетная ручка с единственной командой
    работала бы, но это лишний вызов более тяжёлого эндпоинта на самый частый
    случай в личном диалоге.
    """
    client = MagicMock()
    client.post.return_value = _response({"result": {"offset": 1}})

    with patch.object(publisher, "_http", return_value=client):
        publisher.publish_new_message(9, {"seq": 1, "body": "x"}, [])

    url = client.post.call_args[0][0]
    assert url.endswith("/api")
    assert "commands" not in client.post.call_args[1]["json"]
    assert client.post.call_args[1]["json"]["params"]["channel"] == "chat:9"
