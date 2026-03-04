import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'dart:convert';
import 'dart:async';

// --- 알림 관리 클래스 ---
class NotificationService {
  static final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  static Future<void> init() async {
    tz.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Seoul'));
    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const InitializationSettings initSettings =
        InitializationSettings(android: androidSettings);
    await _notificationsPlugin.initialize(initSettings);
    final androidPlugin =
        _notificationsPlugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin != null)
      await androidPlugin.requestNotificationsPermission();
  }

  static Future<void> scheduleDailyNotification(
      int id, int hour, int minute) async {
    final now = tz.TZDateTime.now(tz.local);
    var scheduledDate =
        tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);
    if (scheduledDate.isBefore(now))
      scheduledDate = scheduledDate.add(const Duration(days: 1));

    await _notificationsPlugin.zonedSchedule(
      id,
      'Daily Task 알림',
      '오늘의 할 일을 확인하셨나요?',
      scheduledDate,
      const NotificationDetails(
          android: AndroidNotificationDetails('habit_id', 'Habit',
              playSound: false, enableVibration: false)),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }

  static Future<void> cancelAll() async =>
      await _notificationsPlugin.cancelAll();
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await NotificationService.init();
  runApp(const GrowingHabitApp());
}

class GrowingHabitApp extends StatelessWidget {
  const GrowingHabitApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(primarySwatch: Colors.indigo, useMaterial3: true),
      home: const MainScreen(),
    );
  }
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});
  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  DateTime _selectedDate = DateTime.now();
  Map<String, dynamic> _dailyRecords = {};
  List<String> _myTasks = [];
  List<String> _alarmTimes = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadData();
    Timer.periodic(const Duration(seconds: 30), (timer) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _myTasks = prefs.getStringList('myTasks') ?? ["물 마시기", "운동하기"];
      _alarmTimes = prefs.getStringList('alarmTimes') ?? ["09:00"];
      String? recordsJson = prefs.getString('dailyRecords');
      if (recordsJson != null) _dailyRecords = jsonDecode(recordsJson);
      _isLoading = false;
    });
  }

  Future<void> _saveData() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('myTasks', _myTasks);
    await prefs.setStringList('alarmTimes', _alarmTimes);
    await prefs.setString('dailyRecords', jsonEncode(_dailyRecords));
    await NotificationService.cancelAll();
    for (int i = 0; i < _alarmTimes.length; i++) {
      final t = _alarmTimes[i].split(':');
      NotificationService.scheduleDailyNotification(
          i, int.parse(t[0]), int.parse(t[1]));
    }
  }

  String _dateKey(DateTime date) => "${date.year}-${date.month}-${date.day}";

  // 1. 수정된 연속 기록 로직: 오늘 체크 안해도 어제까지의 기록 유지
  int _calculateCurrentStreak(String taskName) {
    int streak = 0;
    DateTime today =
        DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);

    // 오늘 체크했는지 확인
    bool doneToday = _dailyRecords[_dateKey(today)]?[taskName] == true;

    // 시작점을 오늘 또는 어제로 설정
    DateTime checkDate =
        doneToday ? today : today.subtract(const Duration(days: 1));

    while (true) {
      String key = _dateKey(checkDate);
      if (_dailyRecords[key] != null && _dailyRecords[key][taskName] == true) {
        streak++;
        checkDate = checkDate.subtract(const Duration(days: 1));
      } else {
        break;
      }
    }
    return streak;
  }

  // 역대 최고 연속 기록 계산
  int _calculateBestStreak(String taskName) {
    int maxStreak = 0;
    int currentCount = 0;

    if (_dailyRecords.isEmpty) return 0;

    // 데이터가 있는 모든 날짜 키들을 가져와서 DateTime 리스트로 변환 및 정렬
    List<DateTime> recordedDates = _dailyRecords.keys.map((key) {
      final parts = key.split('-');
      return DateTime(
          int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2]));
    }).toList()
      ..sort();

    if (recordedDates.isEmpty) return 0;

    // 기록된 첫 날부터 오늘까지 하루씩 대조하며 최고 기록 계산
    DateTime firstDate = recordedDates.first;
    DateTime today =
        DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);

    DateTime iterDate = firstDate;
    while (iterDate.isBefore(today.add(const Duration(days: 1)))) {
      if (_dailyRecords[_dateKey(iterDate)]?[taskName] == true) {
        currentCount++;
        if (currentCount > maxStreak) maxStreak = currentCount;
      } else {
        currentCount = 0;
      }
      // 다음 날로 이동
      iterDate = iterDate.add(const Duration(days: 1));
    }

    return maxStreak;
  }

  // 2. 통계 팝업창 (스크롤 가능하게 수정)
  void _showStatistics() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.emoji_events, color: Colors.amber),
            SizedBox(width: 10),
            Text("명예의 전당")
          ],
        ),
        content: SizedBox(
          // 화면 높이의 약 50%까지만 차지하도록 제한 (에러 방지)
          width: double.maxFinite,
          height: MediaQuery.of(context).size.height * 0.5,
          child: _myTasks.isEmpty
              ? const Center(child: Text("등록된 할 일이 없습니다."))
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: _myTasks.length,
                  separatorBuilder: (context, index) => const Divider(),
                  itemBuilder: (context, index) {
                    String task = _myTasks[index];
                    int current = _calculateCurrentStreak(task);
                    int best = _calculateBestStreak(task);
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(task,
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text("현재: $current일 🔥  |  최고: $best일 🏆"),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text("닫기"))
        ],
      ),
    );
  }

  Widget _buildStatusIcon() {
    double rate = _getCompletionRate(_selectedDate);
    int hour = DateTime.now().hour;
    IconData icon = Icons.sentiment_satisfied_alt;
    Color color = Colors.green;
    String msg = "오늘도 화이팅!";

    if (hour >= 21 && rate < 50) {
      icon = Icons.sentiment_very_dissatisfied;
      color = Colors.red.shade900;
      msg = "정말 화났어요!";
    } else if (hour >= 18 && rate < 50) {
      icon = Icons.sentiment_dissatisfied;
      color = Colors.orange;
      msg = "조금 화나요!";
    }

    return Column(children: [
      Icon(icon, size: 80, color: color),
      const SizedBox(height: 8),
      Text(msg,
          style: TextStyle(
              fontWeight: FontWeight.bold, color: color, fontSize: 16)),
    ]);
  }

  double _getCompletionRate(DateTime date) {
    if (_myTasks.isEmpty) return 0;
    String key = _dateKey(date);
    int doneCount =
        _myTasks.where((t) => _dailyRecords[key]?[t] == true).length;
    return (doneCount / _myTasks.length) * 100;
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading)
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    bool isEditable =
        DateTime.now().difference(_selectedDate).inDays.abs() <= 3;

    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: const Text("Daily Habit",
            style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
              icon: const Icon(Icons.emoji_events, color: Colors.amber),
              onPressed: _showStatistics), // 통계 아이콘
          IconButton(
              icon: const Icon(Icons.add_circle_outline),
              onPressed: _manageTasks),
          IconButton(
              icon: const Icon(Icons.notifications_active_outlined),
              onPressed: _manageAlarms),
        ],
      ),
      body: SingleChildScrollView(
        child: Column(
          children: [
            _buildSimpleCalendar(),
            const SizedBox(height: 20),
            _buildStatusIcon(),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 15),
              child: Text("${_getCompletionRate(_selectedDate).toInt()}% 완료",
                  style: const TextStyle(
                      fontSize: 20, fontWeight: FontWeight.bold)),
            ),
            const Divider(),
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _myTasks.length,
              itemBuilder: (context, index) {
                String task = _myTasks[index];
                int streak = _calculateCurrentStreak(task);
                bool isDone =
                    _dailyRecords[_dateKey(_selectedDate)]?[task] ?? false;
                return ListTile(
                  leading: Badge(
                      label: Text("$streak"),
                      backgroundColor: Colors.orange,
                      child: const Icon(Icons.local_fire_department,
                          color: Colors.orange)),
                  title: Text(task,
                      style: TextStyle(
                          decoration:
                              isDone ? TextDecoration.lineThrough : null,
                          color: isDone ? Colors.grey : Colors.black)),
                  trailing: Checkbox(
                    value: isDone,
                    onChanged: isEditable
                        ? (val) {
                            setState(() {
                              String key = _dateKey(_selectedDate);
                              if (_dailyRecords[key] == null)
                                _dailyRecords[key] = {};
                              _dailyRecords[key][task] = val!;
                            });
                            _saveData();
                          }
                        : null,
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  // --- 알람/Task 관리 로직 (기존 유지) ---
  void _manageAlarms() {
    showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (context) => Padding(
              padding: EdgeInsets.only(
                  bottom: MediaQuery.of(context).viewInsets.bottom),
              child: StatefulBuilder(
                  builder: (context, setModalState) => Container(
                        padding: const EdgeInsets.all(20),
                        height: 350,
                        child: Column(children: [
                          Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text("알람 설정",
                                    style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.bold)),
                                ElevatedButton(
                                    onPressed: () async {
                                      TimeOfDay? p = await showTimePicker(
                                          context: context,
                                          initialTime: TimeOfDay.now());
                                      if (p != null) {
                                        setState(() => _alarmTimes.add(
                                            "${p.hour.toString().padLeft(2, '0')}:${p.minute.toString().padLeft(2, '0')}"));
                                        await _saveData();
                                        setModalState(() {});
                                      }
                                    },
                                    child: const Text("추가"))
                              ]),
                          const Divider(),
                          Expanded(
                              child: ListView(
                                  children: _alarmTimes
                                      .map((t) => ListTile(
                                            leading:
                                                const Icon(Icons.access_time),
                                            title: Text(t),
                                            trailing: IconButton(
                                                icon: const Icon(
                                                    Icons.delete_outline),
                                                onPressed: () async {
                                                  setState(() =>
                                                      _alarmTimes.remove(t));
                                                  await _saveData();
                                                  setModalState(() {});
                                                }),
                                          ))
                                      .toList())),
                        ]),
                      )),
            ));
  }

  void _manageTasks() {
    TextEditingController controller = TextEditingController();
    showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (context) => Padding(
              padding: EdgeInsets.only(
                  bottom: MediaQuery.of(context).viewInsets.bottom),
              child: StatefulBuilder(
                  builder: (context, setModalState) => Container(
                        padding: const EdgeInsets.all(20),
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          const Text("할 일 관리",
                              style: TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.bold)),
                          ..._myTasks.map((t) => ListTile(
                              title: Text(t),
                              trailing: IconButton(
                                  icon: const Icon(Icons.remove_circle_outline),
                                  onPressed: () async {
                                    setState(() => _myTasks.remove(t));
                                    await _saveData();
                                    setModalState(() {});
                                  }))),
                          TextField(
                            controller: controller,
                            autofocus: true,
                            decoration: const InputDecoration(
                                hintText: "새로운 할 일 입력 후 엔터"),
                            onSubmitted: (val) async {
                              if (val.isNotEmpty) {
                                setState(() => _myTasks.add(val));
                                await _saveData();
                                controller.clear();
                                setModalState(() {});
                              }
                            },
                          ),
                          const SizedBox(height: 20),
                        ]),
                      )),
            ));
  }

  Widget _buildSimpleCalendar() {
    return Container(
        height: 80,
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          itemCount: 14,
          itemBuilder: (context, index) {
            DateTime date = DateTime.now().subtract(Duration(days: 7 - index));
            bool isSelected = _dateKey(date) == _dateKey(_selectedDate);
            return GestureDetector(
                onTap: () => setState(() => _selectedDate = date),
                child: Container(
                  width: 55,
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                      color: isSelected ? Colors.indigo : Colors.grey[200],
                      borderRadius: BorderRadius.circular(12)),
                  child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text("${date.day}",
                            style: TextStyle(
                                color: isSelected ? Colors.white : Colors.black,
                                fontWeight: FontWeight.bold)),
                        Text(
                            [
                              "월",
                              "화",
                              "수",
                              "목",
                              "금",
                              "토",
                              "일"
                            ][date.weekday - 1],
                            style: TextStyle(
                                fontSize: 12,
                                color:
                                    isSelected ? Colors.white70 : Colors.grey)),
                      ]),
                ));
          },
        ));
  }
}
