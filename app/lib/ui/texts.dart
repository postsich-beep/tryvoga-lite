/// Тексти інтерфейсу та форматування часу.
///
/// Назви типів тривог і рівнів — переклад кодів джерела, без власних оцінок.
library;

import '../api/client.dart';
import '../api/models.dart';
import '../location/locator.dart';

const appName = 'Відбій';

/// Застереження з docs/legal.md.
const disclaimerText =
    '«Відбій» — неофіційний застосунок. Його назва — не сигнал відбою тривоги. '
    'Він не представляє жоден державний орган, не є каналом оповіщення і не замінює '
    'сирени, державну систему екстрених сповіщень та офіційний застосунок '
    '«Повітряна тривога». Дані можуть надходити із затримкою. '
    'Почули сигнал тривоги — прямуйте до укриття.';

/// Пояснення, чому кнопка «Де я» не знайшла місце.
String locateFailureText(LocateFailure failure) {
  return switch (failure) {
    LocateFailure.denied => 'Без дозволу на геолокацію область можна вибрати на карті.',
    LocateFailure.deniedForever =>
      'Доступ до геолокації заборонено. Дозвіл можна дати в налаштуваннях телефона.',
    LocateFailure.serviceOff => 'Геолокацію на телефоні вимкнено.',
    LocateFailure.timeout => 'Не вдалося визначити місце. Спробуйте ще раз.',
    LocateFailure.unavailable => 'Геолокація недоступна. Виберіть область на карті.',
  };
}

/// Місце поза картою України.
const outsideMapText = 'Ви за межами карти України. Виберіть область на карті.';

/// Про кнопку «Де я»: що відбувається з координатами.
const locationNote =
    'Кнопка «Де я» шукає вашу область на карті прямо на телефоні. '
    'Координати нікуди не передаються: серверу відома лише відкрита область.';

/// Коротка назва локації для підпису біля карти області:
/// «м. Богодухів та Богодухівська територіальна громада» → «м. Богодухів»,
/// «Коломацька територіальна громада» → «Коломацька громада».
String shortLocation(String title) {
  final city = RegExp(r'^(м\. .+?) та ').firstMatch(title);
  if (city != null) {
    return city.group(1)!;
  }
  return title.replaceFirst(' територіальна громада', ' громада');
}

/// Примітка під переліком каналів.
const channelsNote =
    'Канали неофіційні. Це їхні повідомлення, а не інформація застосунку: '
    'застосунок їх не перевіряє, і це не статус тривоги.';

/// Примітка під топом новин: звідки заголовки.
const newsNote =
    'Заголовок — перший рядок допису неофіційного каналу, текст — без змін. '
    'Під кожною новиною — канал і час. Це не інформація застосунку й не статус тривоги.';

/// Примітка під стрічкою: чиї це дописи.
String feedNote(Channel channel) {
  return 'Джерело: Telegram-канал «${channel.title}» (t.me/${channel.id}). '
      'Дописи й зображення належать каналу й показані без змін. '
      'Це не інформація застосунку й не статус тривоги.';
}

/// Назва типу тривоги, як в офіційному застосунку «Повітряна тривога».
String alertTypeLabel(String type) {
  return switch (type) {
    'air_raid' => 'Повітряна тривога',
    'artillery_shelling' => 'Загроза артобстрілу',
    'urban_fights' => 'Загроза вуличних боїв',
    'chemical' => 'Хімічна загроза',
    'nuclear' => 'Радіаційна загроза',
    _ => 'Тривога',
  };
}

String? levelLabel(String? level) {
  return switch (level) {
    'red' => 'Червоний рівень',
    'yellow' => 'Жовтий рівень',
    _ => null,
  };
}

/// Що означає рівень. Формулювання розробників застосунку «Повітряна тривога»
/// (Ajax Systems, 11 вересня 2026 року).
String? levelMeaning(String? level) {
  return switch (level) {
    'red' => 'масована дронова, ракетна або ракетно-дронова загроза',
    'yellow' => 'дронова небезпека',
    _ => null,
  };
}

String coverageLabel(Coverage coverage) {
  return switch (coverage) {
    Coverage.none => 'Тривог немає',
    Coverage.partial => 'У частині області',
    Coverage.active => 'В усій області',
  };
}

String _two(int value) => value.toString().padLeft(2, '0');

/// Час у поясі телефона: «18:53», а для іншого дня — «23.11 18:53».
String formatMoment(DateTime moment, DateTime now) {
  final local = moment.toLocal();
  final today = now.toLocal();
  final time = '${_two(local.hour)}:${_two(local.minute)}';
  final sameDay =
      local.year == today.year && local.month == today.month && local.day == today.day;
  if (sameDay) {
    return time;
  }
  final date = '${_two(local.day)}.${_two(local.month)}';
  return local.year == today.year ? '$date $time' : '$date.${local.year} $time';
}

/// Час із секундами: для позначки «перевірено».
String formatClock(DateTime moment) {
  final local = moment.toLocal();
  return '${_two(local.hour)}:${_two(local.minute)}:${_two(local.second)}';
}

/// Тривалість: «менше хвилини», «12 хв», «1 год 5 хв», «2 дн 3 год».
String formatDuration(Duration duration) {
  if (duration.inMinutes < 1) {
    return 'менше хвилини';
  }
  if (duration.inHours < 1) {
    return '${duration.inMinutes} хв';
  }
  if (duration.inDays < 1) {
    final minutes = duration.inMinutes.remainder(60);
    return minutes == 0
        ? '${duration.inHours} год'
        : '${duration.inHours} год $minutes хв';
  }
  final hours = duration.inHours.remainder(24);
  return hours == 0 ? '${duration.inDays} дн' : '${duration.inDays} дн $hours год';
}

/// «з 18:53, триває 1 год 12 хв».
String sinceLine(DateTime startedAt, DateTime now) {
  final elapsed = now.difference(startedAt);
  final since = 'з ${formatMoment(startedAt, now)}';
  return elapsed.isNegative ? since : '$since, триває ${formatDuration(elapsed)}';
}

/// Заголовок і пояснення для стану, коли статусу немає.
/// У кожному тексті прямо сказано, що статус невідомий: це не «відбій».
({String title, String text}) errorTexts(ApiErrorKind kind) {
  return switch (kind) {
    ApiErrorKind.offline => (
      title: 'Немає зв\'язку із сервером',
      text:
          'Статус тривоги невідомий. Перевірте інтернет. Якщо сервер щойно '
          'запускається, дані з\'являться приблизно за хвилину. '
          'Спроба повторюється автоматично.',
    ),
    ApiErrorKind.noData => (
      title: 'Сервер ще не має свіжих даних',
      text:
          'Статус тривоги невідомий: джерело не відповідає або сервер щойно '
          'запустився. Спроба повторюється автоматично.',
    ),
    ApiErrorKind.notCovered => (
      title: 'Джерело не має даних про цей регіон',
      text: 'Статус тривоги невідомий.',
    ),
    ApiErrorKind.notConfigured => (
      title: 'Сервер не налаштовано',
      text: 'Статус тривоги невідомий: на сервері не задано джерело даних.',
    ),
    ApiErrorKind.server || ApiErrorKind.badResponse => (
      title: 'Помилка сервера',
      text: 'Статус тривоги невідомий. Спроба повторюється автоматично.',
    ),
  };
}

/// «243 тис. підписників», «2,56 млн підписників».
String subscribersLabel(int count) {
  final String number;
  if (count >= 1000000) {
    number = '${(count / 1000000).toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '').replaceAll('.', ',')} млн';
  } else if (count >= 1000) {
    number = '${(count / 1000).round()} тис.';
  } else {
    number = '$count';
  }
  return '$number ${_plural(count >= 1000 ? 5 : count, 'підписник', 'підписники', 'підписників')}';
}

/// «1 канал», «3 канали», «12 каналів».
String channelCountLabel(int count) {
  return '$count ${_plural(count, 'канал', 'канали', 'каналів')}';
}

/// Рядок під заголовком топу новин: «20 найсвіжіших дописів · 10 каналів · 13:05».
String newsSummaryLabel(int posts, int channels, String time) {
  final noun = _plural(posts, 'найсвіжіший допис', 'найсвіжіші дописи', 'найсвіжіших дописів');
  final from = channels == 1 ? 'з 1 каналу' : 'з $channels каналів';
  return '$posts $noun $from · оновлено $time';
}

/// «5 дописів з 3 каналів · найобговорюваніше сьогодні · оновлено 17:43».
String newsTopLabel(int posts, int channels, String period, String time) {
  final noun = _plural(posts, 'допис', 'дописи', 'дописів');
  final from = channels == 1 ? 'з 1 каналу' : 'з $channels каналів';
  return '$posts $noun $from · найобговорюваніше $period · оновлено $time';
}

/// Число переглядів чи реакцій коротко: «412», «5,9 тис», «126 тис», «1,3 млн».
String compactCount(int count) {
  String trim(double value) {
    final text = value.toStringAsFixed(1);
    return (text.endsWith('.0') ? text.substring(0, text.length - 2) : text).replaceAll('.', ',');
  }

  if (count >= 1000000) {
    return '${trim(count / 1000000)} млн';
  }
  if (count >= 10000) {
    return '${(count / 1000).round()} тис';
  }
  if (count >= 1000) {
    return '${trim(count / 1000)} тис';
  }
  return '$count';
}

const _weekdays = ['пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'нд'];

/// Назва дня для вибору: «Сьогодні», «Вчора», «чт, 26.11».
String dayLabel(DateTime day, DateTime now) {
  final local = now.toLocal();
  // Дні рахуються за календарем, без годин: перехід на літній час не зсуває «вчора».
  final today = DateTime.utc(local.year, local.month, local.day);
  final target = DateTime.utc(day.year, day.month, day.day);
  final ago = today.difference(target).inDays;
  if (ago == 0) {
    return 'Сьогодні';
  }
  if (ago == 1) {
    return 'Вчора';
  }
  return '${_weekdays[target.weekday - 1]}, ${_two(target.day)}.${_two(target.month)}';
}

String _plural(int count, String one, String few, String many) {
  final tens = count % 100;
  final units = count % 10;
  if (units == 1 && tens != 11) {
    return one;
  }
  if (units >= 2 && units <= 4 && (tens < 12 || tens > 14)) {
    return few;
  }
  return many;
}

/// Підпис сайту в переліку джерел міста.
String linkKindLabel(String kind) {
  return switch (kind) {
    'council_site' => 'Сайт міської ради',
    'authority_site' => 'Сайт органу влади',
    'public_broadcaster' => 'Суспільне',
    'emergency_service' => 'Служба',
    _ => 'Сайт медіа',
  };
}
