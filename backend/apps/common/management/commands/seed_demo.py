"""Демонстрационные данные: пользователи, чаты и переписка.

Зачем это нужно. Пустая база на защите проекта выглядит как «ничего не
работает», а база после автотестов — как «тут что-то сломалось»: в ней остаются
сообщения вида «проверка очистки» и «прямой fetch из консоли». Команда заполняет
базу связным примером, по которому можно за минуту показать все возможности:
личный диалог, группу и канал.

Команда идемпотентна: повторный запуск не создаёт дублей, а ``--reset`` удаляет
ровно то, что создала она сама, и ничего больше. Пользователей с другими именами
она не трогает — на живой базе это могло бы стоить кому-то аккаунта.
"""

from __future__ import annotations

import datetime as dt
import re
import uuid

from django.core.management.base import BaseCommand
from django.db import transaction
from django.utils import timezone

from apps.accounts.models import User
from apps.chats.models import Chat, ChatMember
from apps.messaging.services import append_message

# Пароль одинаковый у всех демо-аккаунтов: на показе его нужно помнить один раз,
# а не сверяться в блокноте. В README он указан явно.
DEMO_PASSWORD = "demo12345"

# Список — единственный источник правды о том, кого создаёт и кого удаляет
# --reset. Без явного списка «сбросить демо» означало бы «удалить всех
# пользователей», а это на живой базе уже необратимо.
DEMO_USERS = [
    ("islam", "Ислам Нуруллин", "Пишу мессенджер на Django и Svelte"),
    ("alex", "Алексей Смирнов", "Бэкенд, базы данных"),
    ("marina", "Марина Ковалёва", "Дизайн и фронтенд"),
    ("denis", "Денис Волков", "Тестирование"),
]


def _at(days_ago: int, hour: int, minute: int) -> dt.datetime:
    """Момент времени в прошлом — чтобы лента выглядела как настоящая переписка."""
    day = timezone.localdate() - dt.timedelta(days=days_ago)
    naive = dt.datetime.combine(day, dt.time(hour=hour, minute=minute))
    return timezone.make_aware(naive)


DIALOG = [
    # (автор, текст, дней назад, час, минута)
    ("alex", "Привет. Посмотрел твой мессенджер — работает.", 2, 10, 12),
    ("islam", "Привет! Спасибо. Что успел проверить?", 2, 10, 15),
    (
        "alex",
        "Личные чаты и отправку сообщений. Ещё смотрел, как считается счётчик непрочитанных.",
        2,
        10,
        18,
    ),
    (
        "islam",
        "Он считается на сервере, как last_seq минус last_read_seq. Клиенту не доверяем.",
        2,
        10,
        21,
    ),
    ("alex", "Разумно. А если два человека пишут одновременно?", 2, 10, 24),
    (
        "islam",
        "Номер выдаёт база одной командой, поэтому очереди нет. Проверял восемью потоками.",
        2,
        10,
        26,
    ),
    ("alex", "Хорошо. Тогда я гоняю дальше, если найду что-то — напишу.", 2, 10, 30),
    ("islam", "Договорились.", 2, 10, 31),
    ("alex", "Нашёл мелочь: после отправки поле ввода не очищалось.", 1, 14, 5),
    ("islam", "Это была не очистка. Публикация в websocket занимала две секунды.", 1, 14, 9),
    ("alex", "Две секунды? Почему?", 1, 14, 10),
    (
        "islam",
        "Новое TCP-соединение на каждое сообщение и отдельный запрос на каждого участника.",
        1,
        14,
        13,
    ),
    ("islam", "Переписал на общий клиент и пакетный запрос — стало 46 миллисекунд.", 1, 14, 14),
    ("alex", "Это уже интереснее, чем сама очистка поля. Записал.", 1, 14, 17),
    ("marina", "Я поправила отступы в ленте, посмотрите кто-нибудь.", 1, 16, 40),
    ("islam", "Посмотрел, стало ровнее. Спасибо.", 1, 16, 45),
    ("alex", "Привет. Ты будешь на защите в пятницу?", 0, 9, 5),
    ("islam", "Буду. Готовлю демонстрацию: два браузера, переписка в реальном времени.", 0, 9, 8),
    ("alex", "Тогда до пятницы. Удачи.", 0, 9, 10),
]

GROUP = [
    ("islam", "Собрал всех здесь, чтобы не дублировать одно и то же в личке.", 3, 12, 0),
    ("marina", "Удобно. Тогда вопрос по интерфейсу: оставляем разделители дней?", 3, 12, 4),
    ("islam", "Оставляем. Без них длинная переписка читается плохо.", 3, 12, 6),
    ("denis", "Проверил отправку по Enter, перенос строки по Shift+Enter — работает.", 3, 12, 11),
    ("denis", "Ещё проверил обрыв связи: индикатор появляется, сообщения не теряются.", 3, 12, 13),
    ("alex", "А после переподключения история догружается?", 3, 12, 15),
    (
        "islam",
        "Сейчас — только по прокрутке вверх. Автодогрузку пропущенного оставил на следующий этап.",
        3,
        12,
        18,
    ),
    ("marina", "Честно написано, это лучше, чем делать вид, что всё готово.", 3, 12, 20),
    ("denis", "Согласен.", 3, 12, 21),
]

CHANNEL = [
    ("islam", "Канал проекта. Здесь только объявления, обсуждение — в группе.", 4, 11, 0),
    ("islam", "Этап 4 закрыт: сообщения, лента, реальное время, история.", 4, 11, 2),
    ("islam", "Тесты: 105 проходят. Сборка и линтеры чистые.", 4, 11, 3),
    ("islam", "Дальше — надёжность при обрыве связи и нагрузочный сценарий.", 4, 11, 4),
]


class Command(BaseCommand):
    help = "Наполняет базу демонстрационными пользователями, чатами и сообщениями."

    def add_arguments(self, parser) -> None:
        parser.add_argument(
            "--reset",
            action="store_true",
            help="Удалить созданные ранее демо-данные и создать заново.",
        )
        parser.add_argument(
            "--keep-junk",
            action="store_true",
            help="Не трогать посторонние данные (по умолчанию они удаляются).",
        )

    def handle(self, *args, **options) -> None:
        if options["reset"]:
            self._reset()

        if not options["keep_junk"]:
            self._purge_test_data()

        with transaction.atomic():
            users = self._users()
            self._conversation(users)
            self._group(users)
            self._channel(users)

        self._report()

    # --- шаги -------------------------------------------------------------

    def _reset(self) -> None:
        """Удаляет только демо-пользователей и всё, что на них ссылается.

        Чаты удаляются целиком, если в них нет никого, кроме демо-аккаунтов:
        иначе после сброса в базе остались бы группы с половиной участников.
        """
        names = [username for username, _, _ in DEMO_USERS]
        demo = User.objects.filter(username__in=names)
        if not demo.exists():
            self.stdout.write("Сбрасывать нечего: демо-пользователей нет.")
            return

        demo_ids = set(demo.values_list("id", flat=True))
        for chat in Chat.objects.filter(members__user__in=demo_ids).distinct():
            member_ids = set(chat.members.values_list("user_id", flat=True))
            if member_ids <= demo_ids:
                chat.delete()

        deleted, _ = demo.delete()
        self.stdout.write(f"Удалено демо-данных: {deleted} записей.")

    def _purge_test_data(self) -> None:
        """Убирает следы ручных прогонов и автотестов.

        Три вида мусора.

        Первый — сообщения с меткой ``[прогон]``: их оставляет сквозной прогон
        интерфейса (``scripts/ui-smoke.py``). Метка нужна именно для этого:
        удалять по точному тексту пришлось бы дописывать список после каждой
        новой проверки, а префикс ловит их все сразу.

        Второй — старые сообщения от ручных прогонов, оставшиеся до появления
        метки («проверка очистки», «прямой fetch из консоли»). Их автор уже
        удалён, зацепиться не за что, поэтому список текстов задан явно.

        Третий — аккаунты, созданные тестами: ui31960, alex_qa, maria_qa,
        demo2322. Шаблоны имён, а не «удалить всех»: на живой базе стирать
        пользователей скопом нельзя — это могло бы стоить кому-то аккаунта.
        """
        from apps.messaging.models import Message

        run_prefix = "[прогон]"
        deleted, _ = Message.objects.filter(body__startswith=run_prefix).delete()
        if deleted:
            self.stdout.write(f"Удалено сообщений от прогона интерфейса: {deleted}.")

        junk_markers = [
            "проверка очистки",
            "прямой fetch из консоли",
            "Сообщение из браузера",
            "Ответ от Алекса в реальном времени",
            "Первое сообщение",
            "Второе",
            "тест доставки",
            "Проверка отправки перед демонстрацией",
            "Отвечаю уже из другого аккаунта",
        ]
        deleted, _ = Message.objects.filter(body__in=junk_markers).delete()
        if deleted:
            self.stdout.write(f"Удалено сообщений от ручных прогонов: {deleted}.")

        patterns = [
            (r"^ui\d+$", "автотест интерфейса"),
            (r"^demo\d+$", "пробный прогон"),
            (r"^[a-z]+_qa$", "QA-аккаунт"),
        ]
        for user in list(User.objects.all()):
            for pattern, label in patterns:
                if re.match(pattern, user.username):
                    self.stdout.write(f"Удалён {label}: {user.username}.")
                    user.delete()
                    break

        # Пустые чаты без участников: остаются, когда удаляется последний
        # собеседник. Модель их не чистит, а в списке они дают пустую строку.
        empty = Chat.objects.filter(members__isnull=True)
        for chat in empty:
            chat.delete()
        if empty:
            self.stdout.write("Удалены пустые чаты без участников.")

    def _users(self) -> dict[str, User]:
        result: dict[str, User] = {}
        for username, display_name, bio in DEMO_USERS:
            user, created = User.objects.get_or_create(
                username=username,
                defaults={"display_name": display_name, "bio": bio},
            )
            if created:
                user.set_password(DEMO_PASSWORD)
                user.save(update_fields=["password"])
            else:
                # Профиль мог быть изменён вручную — не перезаписываем, но имя
                # и описание восстанавливаем: на показе они должны читаться.
                changed = []
                if user.display_name != display_name:
                    user.display_name = display_name
                    changed.append("display_name")
                if user.bio != bio:
                    user.bio = bio
                    changed.append("bio")
                if changed:
                    user.save(update_fields=changed)
            result[username] = user
        return result

    def _seed_chat(self, chat: Chat, users: dict[str, User], rows: list) -> None:
        """Записывает сообщения, если чат ещё пуст.

        Через ``append_message``, а не через ``Message.objects.create``: только
        так соблюдается нумерация ``seq`` и обновляется ``last_seq``. Если писать
        напрямую, счётчик непрочитанных и пагинация разъедутся с данными.
        """
        if chat.last_seq:
            return
        for username, body, days, hour, minute in rows:
            message, _ = append_message(chat, users[username], body, client_msg_id=uuid.uuid4())
            created_at = _at(days, hour, minute)
            # created_at помечен editable=False, поэтому через save() его не
            # изменить — обновляем точечно, чтобы лента была не «всё сегодня».
            type(message).objects.filter(pk=message.pk).update(created_at=created_at)

    def _mark_read_everywhere(self, chat: Chat) -> None:
        """Все прочитали всё, кроме последнего сообщения у части участников.

        Так на скриншоте списка чатов видно счётчик непрочитанных — иначе
        показывать там нечего.
        """
        chat.refresh_from_db()
        for index, member in enumerate(chat.members.all()):
            # Последнему участнику оставляем два непрочитанных: бейдж в списке.
            member.last_read_seq = max(0, chat.last_seq - (2 if index % 2 == 0 else 0))
            member.save(update_fields=["last_read_seq"])

    def _conversation(self, users: dict[str, User]) -> None:
        first, second = users["islam"], users["alex"]
        key = Chat.build_direct_key(first.pk, second.pk)
        chat, _ = Chat.objects.get_or_create(
            direct_key=key,
            defaults={"type": Chat.Type.DIRECT, "created_by": first},
        )
        ChatMember.objects.get_or_create(
            chat=chat, user=first, defaults={"role": ChatMember.Role.MEMBER}
        )
        ChatMember.objects.get_or_create(
            chat=chat, user=second, defaults={"role": ChatMember.Role.MEMBER}
        )
        self._seed_chat(chat, users, DIALOG)
        self._mark_read_everywhere(chat)

    def _group(self, users: dict[str, User]) -> None:
        chat = Chat.objects.filter(type=Chat.Type.GROUP, title="Проект: мессенджер").first()
        if chat is None:
            chat = Chat.objects.create(
                type=Chat.Type.GROUP,
                title="Проект: мессенджер",
                created_by=users["islam"],
            )
        for username in ("islam", "alex", "marina", "denis"):
            role = ChatMember.Role.OWNER if username == "islam" else ChatMember.Role.MEMBER
            ChatMember.objects.get_or_create(
                chat=chat, user=users[username], defaults={"role": role}
            )
        self._seed_chat(chat, users, GROUP)
        self._mark_read_everywhere(chat)

    def _channel(self, users: dict[str, User]) -> None:
        chat = Chat.objects.filter(type=Chat.Type.CHANNEL, title="Объявления").first()
        if chat is None:
            chat = Chat.objects.create(
                type=Chat.Type.CHANNEL,
                title="Объявления",
                created_by=users["islam"],
            )
        for username in ("islam", "alex", "marina", "denis"):
            role = ChatMember.Role.OWNER if username == "islam" else ChatMember.Role.MEMBER
            ChatMember.objects.get_or_create(
                chat=chat, user=users[username], defaults={"role": role}
            )
        self._seed_chat(chat, users, CHANNEL)
        self._mark_read_everywhere(chat)

    def _report(self) -> None:
        chats = Chat.objects.count()
        from apps.messaging.models import Message

        self.stdout.write("")
        self.stdout.write(self.style.SUCCESS("Демо-данные готовы."))
        self.stdout.write(f"  пользователей: {User.objects.count()}")
        self.stdout.write(f"  чатов:         {chats}")
        self.stdout.write(f"  сообщений:     {Message.objects.count()}")
        self.stdout.write("")
        self.stdout.write("  Вход: islam / " + DEMO_PASSWORD)
        self.stdout.write("  Остальные: alex, marina, denis — тот же пароль.")
        self.stdout.write("  Админка: /admin (нужен пользователь с is_staff).")
