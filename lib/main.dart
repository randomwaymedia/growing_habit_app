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
    if (androidPlugin != null) {
      await androidPlugin.requestNotificationsPermission();
    }
  }

  static Future<void> scheduleDailyNotification(
      int id, int hour, int minute) async {
    final now = tz.TZDateTime.now(tz.local);
    var scheduledDate =
        tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);

    if (scheduledDate.isBefore(now)) {
      scheduledDate = scheduledDate.add(const Duration(days: 1));
    }

    await _notificationsPlugin.zonedSchedule(
      id,
      'Daily Task 알림',
      '오늘의 할 일을 확인하셨나요? 캐릭터가 기다리고 있어요!',
      scheduledDate,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'habit_channel_id',
          'Habit Notifications',
          channelDescription: '습관 형성을 위한 데일리 알림',
          importance: Importance.max,
          priority: Priority.high,
          playSound: false,
          enableVibration: false,
        ),
      ),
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
      final timeParts = _alarmTimes[i].split(':');
      NotificationService.scheduleDailyNotification(
          i, int.parse(timeParts[0]), int.parse(timeParts[1]));
    }
  }

  String _dateKey(DateTime date) => "${date.year}-${date.month}-${date.day}";

  int _calculateStreak(String taskName) {
    int streak = 0;
    DateTime checkDate = DateTime.now();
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

  Widget _buildStatusIcon() {
    double rate = _getCompletionRate(_selectedDate);
    int hour = DateTime.now().hour;
    IconData icon = Icons.sentiment_satisfied_alt;
    Color color = Colors.green;
    String msg = "오늘도 화이팅!";

    if (hour >= 21 && rate < 50) {
      icon = Icons.sentiment_very_dissatisfied;
      color = Colors.red.shade900;
      msg = "정말 화났어요! (21시 이후 50% 미만)";
    } else if (hour >= 18 && rate < 50) {
      icon = Icons.sentiment_dissatisfied;
      color = Colors.orange;
      msg = "조금 화나요! (18시 이후 50% 미만)";
    }

    return Column(
      children: [
        Icon(icon, size: 80, color: color),
        const SizedBox(height: 8),
        Text(msg,
            style: TextStyle(
                fontWeight: FontWeight.bold, color: color, fontSize: 16)),
      ],
    );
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

    DateTime today =
        DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);
    DateTime selectedWithoutTime =
        DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day);
    int diffDays = today.difference(selectedWithoutTime).inDays;
    bool isEditable = diffDays >= 0 && diffDays <= 3;

    return Scaffold(
      // 1. 키보드가 올라올 때 메인 바디 크기가 조절되는 것을 방지
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: const Text("Daily Task",
            style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
              icon: const Icon(Icons.add_circle_outline),
              onPressed: _manageTasks),
          IconButton(
              icon: const Icon(Icons.notifications_active_outlined),
              onPressed: _manageAlarms),
        ],
      ),
      body: SingleChildScrollView(
        // 2. 전체 레이아웃을 스크롤 가능하게 변경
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
              // 3. ListView 대신 Builder와 shrinkWrap 사용
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _myTasks.length,
              itemBuilder: (context, index) {
                String task = _myTasks[index];
                String key = _dateKey(_selectedDate);
                bool isDone = _dailyRecords[key]?[task] ?? false;
                int streak = _calculateStreak(task);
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

  void _manageAlarms() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) => Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: StatefulBuilder(
          builder: (context, setModalState) => Container(
            padding: const EdgeInsets.all(20),
            height: 350,
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text("알람 설정",
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold)),
                    ElevatedButton(
                      onPressed: () async {
                        TimeOfDay? picked = await showTimePicker(
                            context: context, initialTime: TimeOfDay.now());
                        if (picked != null) {
                          setState(() => _alarmTimes.add(
                              "${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}"));
                          await _saveData();
                          setModalState(() {});
                        }
                      },
                      child: const Text("추가"),
                    )
                  ],
                ),
                const Divider(),
                Expanded(
                  child: ListView(
                    children: _alarmTimes
                        .map((time) => ListTile(
                              leading: const Icon(Icons.access_time),
                              title: Text(time),
                              trailing: IconButton(
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () async {
                                    setState(() => _alarmTimes.remove(time));
                                    await _saveData();
                                    setModalState(() {});
                                  }),
                            ))
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _manageTasks() {
    TextEditingController controller = TextEditingController();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true, // 키보드 높이만큼 시트를 올리기 위해 필요
      builder: (context) => Padding(
        // 4. 키보드가 올라온 만큼 하단 여백 추가
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: StatefulBuilder(
          builder: (context, setModalState) => Container(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text("할 일 추가/삭제",
                    style:
                        TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: BoxConstraints(
                      maxHeight: MediaQuery.of(context).size.height * 0.3),
                  child: SingleChildScrollView(
                    child: Column(
                      children: _myTasks
                          .map((t) => ListTile(
                                title: Text(t),
                                dense: true,
                                trailing: IconButton(
                                    icon: const Icon(
                                        Icons.remove_circle_outline,
                                        color: Colors.redAccent),
                                    onPressed: () async {
                                      setState(() => _myTasks.remove(t));
                                      await _saveData();
                                      setModalState(() {});
                                    }),
                              ))
                          .toList(),
                    ),
                  ),
                ),
                TextField(
                  controller: controller,
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: "새로운 할 일 입력 후 엔터",
                    suffixIcon: Icon(Icons.keyboard_return),
                  ),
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
              ],
            ),
          ),
        ),
      ),
    );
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
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: isSelected
                      ? [
                          BoxShadow(
                              color: Colors.indigo.withOpacity(0.3),
                              blurRadius: 4,
                              offset: const Offset(0, 2))
                        ]
                      : null),
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text("${date.day}",
                        style: TextStyle(
                            color: isSelected ? Colors.white : Colors.black,
                            fontWeight: FontWeight.bold,
                            fontSize: 16)),
                    Text(["월", "화", "수", "목", "금", "토", "일"][date.weekday - 1],
                        style: TextStyle(
                            fontSize: 12,
                            color: isSelected ? Colors.white70 : Colors.grey)),
                  ]),
            ),
          );
        },
      ),
    );
  }
}
