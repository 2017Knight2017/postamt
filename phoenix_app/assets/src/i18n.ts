/**
 * Interface texts in English and Russian. `t(key, params)` returns the text in the current
 * language; `{name}` in a text is replaced by `params.name`. The Russian dictionary must have
 * exactly the keys of the English one (the type below enforces it, `bun run i18n:check` double-checks).
 */
const en = {
  "lang.title": "Language",
  "lang.other": "RU",

  "size.envelope": "envelope",
  "size.s": "S",
  "size.m": "M",
  "size.l": "L",
  "type.normal": "normal",
  "type.fragile": "fragile",
  "type.heavy": "heavy",
  "item.film": "film",
  "item.box": "box {size}",
  "item.inside": "{n} inside",
  "item.withFilm": "with film",
  "item.sealed": "sealed",
  "item.open": "open",
  "word.yes": "yes",
  "word.no": "no",
  "word.kg": "{n} kg",

  "station.C.name": "Order counter",
  "station.C.role": "the contents of the order lie here",
  "station.B.name": "Packaging store",
  "station.B.role": "boxes, envelopes and film",
  "station.P.name": "Packing table",
  "station.P.role": "put in a box and seal",
  "station.W.name": "Scale",
  "station.W.role": "weigh the parcel",
  "station.L.name": "Labelling",
  "station.L.role": "stick a six-digit index",
  "station.S.name": "Scanner",
  "station.S.role": "run the parcel through the scanner",
  "station.O.name": "Outlet window",
  "station.O.role": "hand in the finished parcel",
  "station.M.name": "Trash / rejects",
  "station.M.role": "throw away spoiled things",
  "container.envelope": "Envelope (for documents)",
  "container.s": "Box S",
  "container.m": "Box M",
  "container.l": "Box L",
  "container.film": "Film (for fragile things)",

  "help.title": "How to complete an order",
  "help.close": "Close (H)",
  "help.0":
    "Look at the order list on the left: what to pack, which container, whether film and weighing are needed, and the six-digit index.",
  "help.1":
    "Hover a station to see its name. Click a station to open its window. You can act only while standing next to it (within 1.5 cells).",
  "help.2":
    "Order counter (C): press “Take” in the window to pick up the contents of the order.",
  "help.3":
    "Packaging store (B): choose a box or an envelope (and film for fragile things).",
  "help.4":
    "Packing table (P): put the box on the table, then the contents and film from your hands, press “Seal” and wait for the bar.",
  "help.5":
    "Scale (W): needed only if the order has a weight limit. Put the parcel down and press “Weigh”.",
  "help.6":
    "Labelling (L): put the parcel down, type the six-digit index of the order (with the buttons or the keyboard) and press “Stick the index”.",
  "help.7": "Scanner (S): put the parcel down and press “Scan”.",
  "help.8":
    "Outlet window (O): take the parcel in your hands and press “Hand in the parcel”. Take rejects to the trash (M).",
  "help.9":
    "The panel under the screen shows what you carry: you can “Inspect” it (compare the parcel with the order) or “Put on the floor”.",
  "help.10":
    "Controls: WASD — walk, Space — dash, ←→ — rotate the camera, ↑↓ or the mouse wheel — tilt and zoom the camera, click an item on the floor — pick it up, E — quick action at the station in front of you, H — this help, Esc — close a window.",

  "hud.start": "Start match",
  "hud.cancel": "Cancel",
  "hud.settings": "⚙ Settings",
  "hud.leave": "Leave room",
  "hud.help": "? How to play",
  "hud.leaveTitle": "Leave the room?",
  "hud.leaveText":
    "You will return to the site lobby; your score in the match will be frozen.",
  "hud.fold": "Hide ▲",
  "hud.room": "Room {code}",
  "hud.copyLink": "Copy link",
  "set.duration": "Match time, s",
  "set.maxPlayers": "Max players",
  "set.map": "Map",
  "set.sure": "Are you sure?",
  "set.mapChange": "The map will change and all players will spawn again.",
  "set.difficulty": "Order difficulty",
  "set.orderTime": "Order time, lvl {n}, s",
  "set.private": "Private",
  "phase.warmup": "Warm-up",
  "phase.flow": "Flow",
  "phase.chaos": "Chaos",
  "scores.left": " (left)",
  "order.head": "#{id} · lvl {level}",
  "order.urgent": "URGENT ×1.5",
  "order.index": "index ",
  "order.limit": "weight limit {kg} kg",
  "order.noWeigh": "no weighing",
  "order.film": " + film",
  "countdown.soon": "The match starts soon",
  "dialog.yes": "Yes",
  "dialog.cancel": "Cancel",

  "inspect.title": "Parcel inspection",
  "inspect.close": "Close (E / Esc)",
  "inspect.required": "Required",
  "inspect.actual": "Actual",
  "inspect.item": "Item",
  "inspect.damagedTag": " · DAMAGED",
  "inspect.contents": "Contents",
  "inspect.box": "Container",
  "inspect.film": "Film",
  "inspect.weight": "Weight",
  "inspect.notChecked": "not checked",
  "inspect.sticker": "Sticker index",
  "inspect.noSticker": "no sticker",
  "inspect.weighed": "Weighed",
  "inspect.notNeeded": "not needed",
  "inspect.scanner": "Scanner",
  "inspect.state": "State",
  "inspect.intact": "intact",
  "inspect.damaged": "DAMAGED",

  "results.title": "Match results",
  "results.player": "Player",
  "results.points": "Points",
  "results.clean": "Clean deliveries",
  "results.back": "Back to the lobby",
  "results.continue": "Continue",

  "win.close": "Close (Esc)",
  "win.far": "Too far: come closer (within 1.5 cells)",
  "win.hands": "In hands: {item}",
  "win.nothing": "nothing",
  "win.onStation": "On the station: {items}",
  "win.empty": "empty",
  "win.put": "Put from hands",
  "win.putItem": "{label}: {item}",
  "win.take": "Take from the station",
  "win.working": "Working…",
  "win.c.empty": "Nothing here yet: wait for a new order",
  "win.c.take": "Take: {item}",
  "win.b.left": "{n} left",
  "win.b.none": "out",
  "win.p.put": "Put on the table",
  "win.p.seal": "Seal",
  "win.p.note":
    "First put a box on the table, then put the contents in it (and film for fragile things), then seal it.",
  "win.w.weigh": "Weigh",
  "win.s.scan": "Scan",
  "win.sealedNeeded": "A sealed parcel is needed.",
  "win.weight": "Weight: {kg} kg",
  "win.l.index": "Index (6 digits):",
  "win.l.clear": "Clear",
  "win.l.apply": "Stick the index",
  "win.o.deliver": "Hand in the parcel",
  "win.o.note": "A sealed parcel from your hands is handed in.",
  "win.m.confirm": "Really throw it away?",
  "win.m.throw": "Throw away: {item}",
  "win.m.throwHands": "Throw away from hands",
  "hand.bar": "In hands: {item}",
  "hand.inspect": "Inspect",
  "hand.drop": "Put on the floor",

  "lobby.nick": "Nick",
  "lobby.code": "Room code (empty: a random public room)",
  "lobby.join": "Join a room",
  "lobby.create": "Create a room",
  "lobby.board": "Leaderboard · online",
  "lobby.points": "{n} pts",
  "lobby.logout": "Log out",
  "lobby.accountNick": "Account nick",
  "lobby.password": "Password (8+ characters)",
  "lobby.login": "Log in",
  "lobby.register": "Register",
  "lobby.boardEmpty":
    "Players with accounts who are online will appear here. Match points accumulate on the account only.",

  "err.tooMany": "Too many attempts, wait a minute",
  "err.badCreds": "Wrong nick or password",
  "err.nick": "Nick",
  "err.password": "Password",
  "err.failed": "The request failed",
  "err.lenMin": "at least {n} characters",
  "err.lenMax": "at most {n} characters",
  "err.blank": "cannot be empty",
  "err.format": "invalid format",
  "err.nick_chars": "letters, digits, space, _ and - only",
  "err.nick_taken": "this nick is taken",
  "err.room_not_found": "No room with this code",
  "err.no_public_rooms": "No free public rooms",
  "err.room_full": "The room is full",
  "err.match_in_progress": "A match is already running in this room",
  "err.bad_nick": "Nick: 1 to 16 characters",
  "err.bad_appearance": "Unknown look",
  "err.not_owner": "Only the room owner can do this",
  "err.physics_unavailable": "The physics service is unavailable, try later",
  "err.timeout": "The server does not respond",
  "err.already_joined": "You are already in this room",
  "err.bad_duration": "Match time: 30 s to 30 min",
  "err.bad_max_players": "Max players: 1 to 16",
  "err.fewer_than_current_players":
    "There are more players in the room than the chosen maximum",
  "err.bad_difficulty": "Invalid difficulty range",
  "err.bad_order_time": "Order time: 10 to 600 s",
  "err.unknown_map": "Unknown map",
  "err.invalidMap": "The map did not pass validation: {msg}",
  "err.generic": "Error: {msg}",
  "err.fatal": "Could not start the game: {msg}",
} as const;

export type Key = keyof typeof en;

const ru: Record<Key, string> = {
  "lang.title": "Язык",
  "lang.other": "EN",

  "size.envelope": "конверт",
  "size.s": "S",
  "size.m": "M",
  "size.l": "L",
  "type.normal": "обычное",
  "type.fragile": "хрупкое",
  "type.heavy": "тяжёлое",
  "item.film": "плёнка",
  "item.box": "коробка {size}",
  "item.inside": "внутри {n}",
  "item.withFilm": "с плёнкой",
  "item.sealed": "запечатана",
  "item.open": "открыта",
  "word.yes": "да",
  "word.no": "нет",
  "word.kg": "{n} кг",

  "station.C.name": "Приём заказов",
  "station.C.role": "здесь лежит содержимое заказа",
  "station.B.name": "Склад тары",
  "station.B.role": "коробки, конверты и плёнка",
  "station.P.name": "Упаковка",
  "station.P.role": "уложить в коробку и запечатать",
  "station.W.name": "Весы",
  "station.W.role": "взвесить посылку",
  "station.L.name": "Маркировка",
  "station.L.role": "наклеить шестизначный индекс",
  "station.S.name": "Сканер",
  "station.S.role": "пропустить посылку через сканер",
  "station.O.name": "Окно отправки",
  "station.O.role": "сдать готовую посылку",
  "station.M.name": "Мусор / брак",
  "station.M.role": "выбросить испорченное",
  "container.envelope": "Конверт (для документов)",
  "container.s": "Коробка S",
  "container.m": "Коробка M",
  "container.l": "Коробка L",
  "container.film": "Плёнка (для хрупкого)",

  "help.title": "Как выполнить заказ",
  "help.close": "Закрыть (H)",
  "help.0":
    "Посмотрите заказ в списке слева: что положить, какая нужна тара, нужна ли плёнка, взвешивание и шестизначный индекс.",
  "help.1":
    "Наведите мышь на станцию, чтобы увидеть её название. Нажмите на станцию, откроется её окно. Действовать можно, только если вы стоите рядом (в радиусе 1,5 клетки).",
  "help.2":
    "Приём заказов (C): нажмите «Забрать» в окне — вы возьмёте содержимое заказа.",
  "help.3":
    "Склад тары (B): выберите коробку или конверт (для хрупкого ещё и плёнку).",
  "help.4":
    "Упаковка (P): положите коробку на стол, затем содержимое и плёнку из рук, нажмите «Запечатать» и дождитесь полосы.",
  "help.5":
    "Весы (W): нужны только если в заказе есть лимит веса. Положите посылку и нажмите «Взвесить».",
  "help.6":
    "Маркировка (L): положите посылку, наберите шестизначный индекс из заказа (кнопками или с клавиатуры) и нажмите «Наклеить индекс».",
  "help.7": "Сканер (S): положите посылку и нажмите «Сканировать».",
  "help.8":
    "Окно отправки (O): возьмите посылку в руки и нажмите «Сдать посылку». Брак несите в мусор (M).",
  "help.9":
    "Под экраном показано, что у вас в руках: можно «Осмотреть» (сравнить посылку с заказом) или «Положить на пол».",
  "help.10":
    "Управление: WASD — ходьба, Пробел — рывок, ←→ — поворот камеры, ↑↓ или колёсико мыши — наклон и приближение камеры, клик по предмету на полу — поднять, E — быстрый вариант действия у станции перед вами, H — эта подсказка, Esc — закрыть окно.",

  "hud.start": "Начать матч",
  "hud.cancel": "Отменить",
  "hud.settings": "⚙ Настройки",
  "hud.leave": "Выйти из комнаты",
  "hud.help": "? Как играть",
  "hud.leaveTitle": "Выйти из комнаты?",
  "hud.leaveText":
    "Вы вернётесь в лобби сайта, ваш счёт в матче будет заморожен.",
  "hud.fold": "Скрыть ▲",
  "hud.room": "Комната {code}",
  "hud.copyLink": "Копировать ссылку",
  "set.duration": "Время матча, с",
  "set.maxPlayers": "Максимум игроков",
  "set.map": "Карта",
  "set.sure": "Вы уверены?",
  "set.mapChange": "Карта изменится, все игроки появятся заново.",
  "set.difficulty": "Сложность заказов",
  "set.orderTime": "Время заказа, ур. {n}, с",
  "set.private": "Приватная",
  "phase.warmup": "Разогрев",
  "phase.flow": "Поток",
  "phase.chaos": "Хаос",
  "scores.left": " (вышел)",
  "order.head": "#{id} · ур. {level}",
  "order.urgent": "СРОЧНО ×1,5",
  "order.index": "индекс ",
  "order.limit": "лимит веса {kg} кг",
  "order.noWeigh": "без взвешивания",
  "order.film": " + плёнка",
  "countdown.soon": "Матч скоро начнётся",
  "dialog.yes": "Да",
  "dialog.cancel": "Отмена",

  "inspect.title": "Осмотр посылки",
  "inspect.close": "Закрыть (E / Esc)",
  "inspect.required": "Требуется",
  "inspect.actual": "Фактически",
  "inspect.item": "Предмет",
  "inspect.damagedTag": " · ПОВРЕЖДЕНО",
  "inspect.contents": "Содержимое",
  "inspect.box": "Тара",
  "inspect.film": "Плёнка",
  "inspect.weight": "Вес",
  "inspect.notChecked": "не проверяется",
  "inspect.sticker": "Индекс на стикере",
  "inspect.noSticker": "нет стикера",
  "inspect.weighed": "Взвешена",
  "inspect.notNeeded": "не нужно",
  "inspect.scanner": "Сканер",
  "inspect.state": "Состояние",
  "inspect.intact": "целая",
  "inspect.damaged": "ПОВРЕЖДЕНА",

  "results.title": "Итоги матча",
  "results.player": "Игрок",
  "results.points": "Очки",
  "results.clean": "Чистых сдач",
  "results.back": "Вернуться в лобби",
  "results.continue": "Продолжить",

  "win.close": "Закрыть (Esc)",
  "win.far": "Далеко: подойдите ближе (в радиусе 1,5 клетки)",
  "win.hands": "В руках: {item}",
  "win.nothing": "ничего",
  "win.onStation": "На станции: {items}",
  "win.empty": "пусто",
  "win.put": "Положить из рук",
  "win.putItem": "{label}: {item}",
  "win.take": "Забрать со станции",
  "win.working": "Выполняется…",
  "win.c.empty": "Пока пусто: ждите нового заказа",
  "win.c.take": "Забрать: {item}",
  "win.b.left": "осталось {n}",
  "win.b.none": "нет",
  "win.p.put": "Положить на стол",
  "win.p.seal": "Запечатать",
  "win.p.note":
    "Сначала поставьте коробку, затем положите в неё содержимое (и плёнку для хрупкого), потом запечатайте.",
  "win.w.weigh": "Взвесить",
  "win.s.scan": "Сканировать",
  "win.sealedNeeded": "Нужна запечатанная посылка.",
  "win.weight": "Вес: {kg} кг",
  "win.l.index": "Индекс (6 цифр):",
  "win.l.clear": "Сброс",
  "win.l.apply": "Наклеить индекс",
  "win.o.deliver": "Сдать посылку",
  "win.o.note": "Сдаётся запечатанная посылка из рук.",
  "win.m.confirm": "Точно выбросить?",
  "win.m.throw": "Выбросить: {item}",
  "win.m.throwHands": "Выбросить из рук",
  "hand.bar": "В руках: {item}",
  "hand.inspect": "Осмотреть",
  "hand.drop": "Положить на пол",

  "lobby.nick": "Ник",
  "lobby.code": "Код комнаты (пусто — случайная публичная)",
  "lobby.join": "Зайти в комнату",
  "lobby.create": "Создать комнату",
  "lobby.board": "Лидерборд · онлайн",
  "lobby.points": "{n} очк.",
  "lobby.logout": "Выйти",
  "lobby.accountNick": "Ник аккаунта",
  "lobby.password": "Пароль (от 8 символов)",
  "lobby.login": "Войти",
  "lobby.register": "Зарегистрироваться",
  "lobby.boardEmpty":
    "Здесь появятся игроки с аккаунтами, которые сейчас онлайн. Очки за матчи копятся только на аккаунте.",

  "err.tooMany": "Слишком много попыток, подождите минуту",
  "err.badCreds": "Неверный ник или пароль",
  "err.nick": "Ник",
  "err.password": "Пароль",
  "err.failed": "Не удалось выполнить запрос",
  "err.lenMin": "не меньше {n} символов",
  "err.lenMax": "не больше {n} символов",
  "err.blank": "не может быть пустым",
  "err.format": "неверный формат",
  "err.nick_chars": "допустимы буквы, цифры, пробел, _ и -",
  "err.nick_taken": "ник уже занят",
  "err.room_not_found": "Комната с таким кодом не найдена",
  "err.no_public_rooms": "Нет свободных публичных комнат",
  "err.room_full": "Комната заполнена",
  "err.match_in_progress": "В этой комнате матч уже идёт",
  "err.bad_nick": "Ник: от 1 до 16 символов",
  "err.bad_appearance": "Неизвестный внешний вид",
  "err.not_owner": "Это может только автор комнаты",
  "err.physics_unavailable": "Сервис физики недоступен, попробуйте позже",
  "err.timeout": "Сервер не отвечает",
  "err.already_joined": "Вы уже в этой комнате",
  "err.bad_duration": "Время матча: от 30 с до 30 мин",
  "err.bad_max_players": "Максимум игроков: от 1 до 16",
  "err.fewer_than_current_players":
    "Игроков в комнате больше, чем выбранный максимум",
  "err.bad_difficulty": "Неверный диапазон сложности",
  "err.bad_order_time": "Время заказа: от 10 до 600 с",
  "err.unknown_map": "Неизвестная карта",
  "err.invalidMap": "Карта не прошла проверку: {msg}",
  "err.generic": "Ошибка: {msg}",
  "err.fatal": "Не удалось запустить игру: {msg}",
};

export type Lang = "en" | "ru";
const DICT: Record<Lang, Record<Key, string>> = { en, ru };
const STORE = "postamt.lang";

function detect(): Lang {
  if (typeof localStorage === "undefined") return "en"; // the dictionary check runs outside a browser
  const saved = localStorage.getItem(STORE);
  if (saved === "en" || saved === "ru") return saved;
  return navigator.language.toLowerCase().startsWith("ru") ? "ru" : "en";
}

let lang: Lang = detect();
const listeners = new Set<() => void>();
if (typeof document !== "undefined") document.documentElement.lang = lang;

export function getLang(): Lang {
  return lang;
}

export function setLang(next: Lang): void {
  if (next === lang) return;
  lang = next;
  localStorage.setItem(STORE, next);
  document.documentElement.lang = next;
  for (const cb of listeners) cb();
}

/** Called after the language changed (to redraw what is on screen). */
export function onLang(cb: () => void): void {
  listeners.add(cb);
}

export function t(
  key: Key,
  params: Record<string, string | number> = {},
): string {
  return DICT[lang][key].replace(/\{(\w+)\}/g, (_, k: string) =>
    String(params[k] ?? `{${k}}`),
  );
}

/** Whether a string is a dictionary key (server error codes are mapped this way). */
export function hasKey(key: string): key is Key {
  return key in en;
}

export const DICTIONARIES = DICT;
