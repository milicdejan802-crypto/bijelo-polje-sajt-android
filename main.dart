import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:webview_flutter/webview_flutter.dart';

const red = Color(0xFFC71925);
const dark = Color(0xFF202124);

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();
final FlutterLocalNotificationsPlugin localNotifications =
    FlutterLocalNotificationsPlugin();
const AndroidNotificationChannel newsNotificationChannel =
    AndroidNotificationChannel(
  'news_updates',
  'Nove vijesti',
  description: 'Obavještenja o novim vijestima sa portala Bijelo Polje sajt.',
  importance: Importance.high,
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  await localNotifications.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    ),
    onDidReceiveNotificationResponse: (NotificationResponse response) {
      final newsId = response.payload;
      if (newsId != null && newsId.isNotEmpty) {
        _openNewsById(newsId);
      }
    },
  );
  final androidNotifications = localNotifications
      .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
  await androidNotifications?.createNotificationChannel(newsNotificationChannel);
  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment('SUPABASE_ANON_KEY');
  if (url.isNotEmpty && key.isNotEmpty) {
    await Supabase.initialize(url: url, anonKey: key);
  }
  runApp(const BijeloPoljeApp());
  if (url.isNotEmpty && key.isNotEmpty) {
    _configurePushNotifications();
  }
}

Future<void> _configurePushNotifications() async {
  try {
    final messaging = FirebaseMessaging.instance;
    await messaging.requestPermission(
      alert: true, badge: true, sound: true,
    );
    // Registracija se ponavlja nakon prijave korisnika, jer baza može
    // zahtijevati autentifikovanu sesiju za upis tokena.
    Future<void> saveToken(String token) async {
      if (db.auth.currentUser == null) {
        debugPrint('FCM token nije upisan: korisnik još nije prijavljen.');
        return;
      }
      try {
        await _registerDeviceToken(token);
        debugPrint('FCM token uspješno upisan u device_tokens.');
      } catch (e) {
        debugPrint('FCM token registration failed: $e');
      }
    }

    final token = await messaging.getToken();
    if (token != null && db.auth.currentUser != null) {
      await saveToken(token);
    } else if (token == null) {
      debugPrint('Firebase nije vratio FCM token.');
    }
    messaging.onTokenRefresh.listen(saveToken);
    db.auth.onAuthStateChange.listen((data) {
      if (data.session != null) {
        messaging.getToken().then((value) {
          if (value != null) saveToken(value);
        }).catchError((e) {
          debugPrint('FCM token refresh after login failed: $e');
        });
      }
    });
    FirebaseMessaging.onMessage.listen((RemoteMessage message) async {
      final title = message.notification?.title ??
          message.data['title']?.toString() ?? 'Bijelo Polje sajt';
      final body = message.notification?.body ??
          message.data['body']?.toString() ?? 'Objavljena je nova vijest.';
      await localNotifications.show(
        id: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            newsNotificationChannel.id,
            newsNotificationChannel.name,
            channelDescription: newsNotificationChannel.description,
            importance: Importance.high,
            priority: Priority.high,
            icon: '@mipmap/ic_launcher',
          ),
        ),
        payload: message.data['news_id']?.toString(),
      );
    });
    FirebaseMessaging.onMessageOpenedApp.listen(_openNewsFromPush);
    final initialMessage = await messaging.getInitialMessage();
    if (initialMessage != null) {
      await Future<void>.delayed(const Duration(milliseconds: 700));
      await _openNewsFromPush(initialMessage);
    }
  } catch (e) {
    debugPrint('Push notification setup failed: $e');
  }
}

Future<void> _openNewsFromPush(RemoteMessage message) async {
  final newsId = message.data['news_id']?.toString();
  if (newsId != null && newsId.isNotEmpty) {
    await _openNewsById(newsId);
  }
}

Future<void> _openNewsById(String newsId) async {
  if (newsId.isEmpty || !backendReady) return;
  try {
    // Sačekaj da se Flutter Navigator podigne ako je aplikacija tek otvorena.
    for (var attempt = 0; attempt < 10; attempt++) {
      if (appNavigatorKey.currentState != null) break;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    final row = await db.from('news').select('*').eq('id', newsId).maybeSingle();
    if (row == null) return;
    final item = NewsItem.fromMap(Map<String, dynamic>.from(row));
    appNavigatorKey.currentState?.push(
      MaterialPageRoute(builder: (_) => NewsDetailPage(item: item)),
    );
  } catch (e) {
    debugPrint('Could not open news from notification: $e');
  }
}

bool get backendReady {
  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment('SUPABASE_ANON_KEY');
  return url.isNotEmpty && key.isNotEmpty;
}

SupabaseClient get db => Supabase.instance.client;

Future<void> _registerDeviceToken(String token) async {
  final response = await db.functions.invoke(
    'register-device-token',
    body: {'token': token},
  );
  if (response.status < 200 || response.status >= 300) {
    throw Exception('Registracija uređaja nije uspjela: ${response.data}');
  }
}

class BijeloPoljeApp extends StatelessWidget {
  const BijeloPoljeApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        navigatorKey: appNavigatorKey,
        title: 'Bijelo Polje sajt',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: red, primary: red),
          scaffoldBackgroundColor: const Color(0xFFF6F6F6),
          appBarTheme:
              const AppBarTheme(backgroundColor: red, foregroundColor: Colors.white),
          useMaterial3: true,
        ),
        home: const HomePage(),
      );
}

class NewsItem {
  final String id, title, summary, body, category, imageUrl;
  final DateTime? publishedAt;
  NewsItem.fromMap(Map<String, dynamic> m)
      : id = '${m['id'] ?? ''}',
        title = '${m['title'] ?? ''}',
        summary = '${m['summary'] ?? ''}',
        body = '${m['content'] ?? ''}',
        category = '${m['category_name'] ?? m['category'] ?? 'Vijesti'}',
        imageUrl = '${m['image_url'] ?? ''}',
        publishedAt = DateTime.tryParse('${m['published_at'] ?? ''}');
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int tab = 0, slide = 0;
  bool loading = false;
  List<NewsItem> news = [];
  List<String> categories = [];
  String? loadError, categoryError;

  @override
  void initState() {
    super.initState();
    loadNews();
    loadCategories();
  }

  Future<void> loadNews() async {
    if (!backendReady) {
      if (mounted) setState(() => loading = false);
      return;
    }
    if (mounted) setState(() => loading = true);
    try {
      final data = await db.from('news').select('*').eq('is_published', true)
          .order('published_at', ascending: false).limit(40);
      news = (data as List)
          .map((e) => NewsItem.fromMap(Map<String, dynamic>.from(e)))
          .toList();
      loadError = null;
      if (news.isNotEmpty) slide = slide % (news.length < 4 ? news.length : 4);
    } catch (e) {
      loadError = e.toString();
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> loadCategories() async {
    if (!backendReady) return;
    try {
      final data = await db.from('categories').select('name').order('name');
      if (!mounted) return;
      setState(() {
        categories = (data as List)
            .map((e) => '${e['name']}')
            .where((v) => v.isNotEmpty)
            .toList();
        categoryError = null;
      });
    } catch (e) {
      if (mounted) setState(() => categoryError = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _home(),
      _categoryPage(),
      const MediaPage(video: false),
      const MediaPage(video: true),
      const PollsPage(),
      const AuthPage(),
    ];
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('BIJELO POLJE SAJT',
                style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: .4)),
            Text('VIJESTI • INFORMACIJE • DOGAĐAJI',
                style: TextStyle(fontSize: 9, letterSpacing: 1.1)),
          ],
        ),
        actions: [
          IconButton(onPressed: loadNews, icon: const Icon(Icons.refresh)),
          IconButton(
              onPressed: () => showSearch(
                  context: context, delegate: NewsSearch(news)),
              icon: const Icon(Icons.search)),
        ],
      ),
      body: IndexedStack(index: tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (v) => setState(() => tab = v),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: 'Početna'),
          NavigationDestination(
              icon: Icon(Icons.grid_view), label: 'Kategorije'),
          NavigationDestination(
              icon: Icon(Icons.photo_library_outlined), label: 'Galerija'),
          NavigationDestination(
              icon: Icon(Icons.play_circle_outline), label: 'Video'),
          NavigationDestination(
              icon: Icon(Icons.poll_outlined), label: 'Ankete'),
          NavigationDestination(
              icon: Icon(Icons.person_outline), label: 'Prijava / registracija'),
        ],
      ),
    );
  }

  Widget _home() {
    final latest = news.take(4).toList();
    return RefreshIndicator(
      onRefresh: loadNews,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          const Text('NAJNOVIJE VIJESTI',
              style: TextStyle(
                  fontWeight: FontWeight.w900, fontSize: 19, color: dark)),
          const SizedBox(height: 12),
          if (!backendReady)
            const SetupNotice()
          else if (loading)
            const SizedBox(
                height: 170, child: Center(child: CircularProgressIndicator()))
          else if (loadError != null)
            ErrorNotice(
                title: 'Greška pri učitavanju vijesti',
                details: loadError!,
                onRetry: loadNews)
          else if (latest.isEmpty)
            const EmptyNotice(text: 'Još nema objavljenih vijesti.')
          else
            _slider(latest),
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Posljednje objave',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 19)),
              TextButton(onPressed: loadNews, child: const Text('Osvježi')),
            ],
          ),
          if (news.isEmpty && backendReady && !loading)
            const EmptyNotice(
                text: 'Vijesti će se pojaviti ovdje nakon objavljivanja.')
          else
            ...news.map((n) => NewsCard(
                item: n,
                onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => NewsDetailPage(item: n))))),
        ],
      ),
    );
  }

  Widget _slider(List<NewsItem> items) => Column(
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => NewsDetailPage(
                          item: items[slide % items.length]))),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(fit: StackFit.expand, children: [
                    _image(items[slide % items.length].imageUrl),
                    DecoratedBox(
                      decoration: BoxDecoration(
                          gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                            Colors.transparent,
                            Colors.black.withOpacity(.88)
                          ])),
                    ),
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 18,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 5),
                            decoration: BoxDecoration(
                                color: red,
                                borderRadius: BorderRadius.circular(4)),
                            child: const Text('ISTAKNUTO',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold)),
                          ),
                          const SizedBox(height: 8),
                          Text(items[slide % items.length].title,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 19)),
                        ],
                      ),
                    ),
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Row(
                        children: List.generate(
                            items.length,
                            (i) => GestureDetector(
                                  onTap: () => setState(() => slide = i),
                                  child: Container(
                                      width: 8,
                                      height: 8,
                                      margin: const EdgeInsets.all(3),
                                      decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: i == slide
                                              ? Colors.white
                                              : Colors.white54)),
                                )),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(
                items.length,
                (i) => TextButton(
                    onPressed: () => setState(() => slide = i),
                    child: Text('${i + 1}',
                        style: TextStyle(
                            color: i == slide ? red : Colors.grey,
                            fontWeight: FontWeight.bold)))),
          ),
        ],
      );

  Widget _categoryPage() => RefreshIndicator(
        onRefresh: loadCategories,
        child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('KATEGORIJE',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
              const SizedBox(height: 12),
              if (!backendReady)
                const SetupNotice()
              else if (categoryError != null)
                ErrorNotice(
                    title: 'Greška pri učitavanju kategorija',
                    details: categoryError!,
                    onRetry: loadCategories)
              else if (categories.isEmpty)
                const EmptyNotice(
                    text:
                        'Kategorije će se prikazati kada se učitaju iz portala.')
              else
                ...categories.map((name) => Card(
                      child: ListTile(
                        leading:
                            const Icon(Icons.folder_outlined, color: red),
                        title: Text(name,
                            style:
                                const TextStyle(fontWeight: FontWeight.bold)),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () {
                          final selected =
                              news.where((n) => n.category == name).toList();
                          Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => CategoryNewsPage(
                                      title: name, items: selected)));
                        },
                      ),
                    )),
            ]),
      );
}

Widget _image(String url) {
  if (url.isEmpty) {
    return Container(
        color: const Color(0xFFE5E5E5),
        child: const Center(
            child: Icon(Icons.newspaper, size: 52, color: red)));
  }
  return Image.network(url,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => Container(
          color: const Color(0xFFE5E5E5),
          child: const Center(
              child: Icon(Icons.image_not_supported_outlined,
                  color: red, size: 40))));
}

class NewsCard extends StatelessWidget {
  final NewsItem item;
  final VoidCallback onTap;
  const NewsCard({super.key, required this.item, required this.onTap});
  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Row(children: [
            SizedBox(width: 118, height: 104, child: _image(item.imageUrl)),
            Expanded(
                child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.category.toUpperCase(),
                              style: const TextStyle(
                                  color: red,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w900)),
                          const SizedBox(height: 5),
                          Text(item.title,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 14)),
                          if (item.publishedAt != null) ...[
                            const SizedBox(height: 5),
                            Text(
                                '${item.publishedAt!.day}.${item.publishedAt!.month}.${item.publishedAt!.year}.',
                                style: const TextStyle(
                                    color: Colors.grey, fontSize: 11)),
                          ],
                        ]))),
          ]),
        ),
      );
}

class CategoryNewsPage extends StatelessWidget {
  final String title;
  final List<NewsItem> items;
  const CategoryNewsPage(
      {super.key, required this.title, required this.items});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: items.isEmpty
            ? const EmptyNotice(
                text: 'Trenutno nema objavljenih vijesti u ovoj kategoriji.')
            : ListView(
                padding: const EdgeInsets.all(16),
                children: items
                    .map((n) => NewsCard(
                        item: n,
                        onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => NewsDetailPage(item: n)))))
                    .toList()),
      );
}

class NewsDetailPage extends StatefulWidget {
  final NewsItem item;
  const NewsDetailPage({super.key, required this.item});
  @override
  State<NewsDetailPage> createState() => _NewsDetailPageState();
}

class _NewsDetailPageState extends State<NewsDetailPage> {
  final commentController = TextEditingController();
  List<Map<String, dynamic>> comments = [];
  bool loading = true, sending = false;
  bool approved = false;
  String? commentError;

  @override
  void initState() {
    super.initState();
    loadComments();
    checkApproval();
  }

  Future<void> checkApproval() async {
    if (!backendReady || db.auth.currentUser == null) {
      if (mounted) setState(() => approved = false);
      return;
    }
    try {
      final row = await db
          .from('profiles')
          .select('is_approved')
          .eq('id', db.auth.currentUser!.id)
          .maybeSingle();
      if (mounted) setState(() => approved = row?['is_approved'] == true);
    } catch (_) {
      if (mounted) setState(() => approved = false);
    }
  }

  Future<void> loadComments() async {
    if (!backendReady || widget.item.id.isEmpty) {
      if (mounted) setState(() => loading = false);
      return;
    }
    try {
      final data = await db
          .from('comments')
          .select('id, content, created_at')
          .eq('news_id', widget.item.id)
          .order('created_at', ascending: false);
      comments = (data as List)
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      commentError = null;
    } catch (e) {
      commentError = e.toString();
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> sendComment() async {
    final user = db.auth.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Prijavite se da biste mogli komentarisati.')));
      return;
    }
    final content = commentController.text.trim();
    if (content.isEmpty) return;
    setState(() => sending = true);
    try {
      await db.from('comments').insert({
        'news_id': widget.item.id,
        'user_id': user.id,
        'content': content,
      });
      commentController.clear();
      await loadComments();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Komentar je objavljen.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Komentar nije objavljen. Nalog mora biti odobren. Detalji: $e')));
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  void dispose() {
    commentController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Bijelo Polje sajt')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: _image(widget.item.imageUrl))),
          const SizedBox(height: 14),
          Text(widget.item.category.toUpperCase(),
              style: const TextStyle(color: red, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          Text(widget.item.title,
              style:
                  const TextStyle(fontSize: 25, fontWeight: FontWeight.w900)),
          const SizedBox(height: 12),
          if (widget.item.summary.isNotEmpty)
            Text(widget.item.summary,
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 16),
          Text(widget.item.body,
              style: const TextStyle(fontSize: 16, height: 1.55)),
          const SizedBox(height: 28),
          const Divider(),
          const Text('KOMENTARI',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
          const SizedBox(height: 10),
          if (db.auth.currentUser == null)
            const Text('Za komentarisanje se prijavite na svoj nalog.')
          else if (!approved)
            const Text(
                'Vaš nalog još nije odobren. Komentarisanje će biti omogućeno nakon odobrenja administratora.')
          else ...[
            TextField(
              controller: commentController,
              minLines: 2,
              maxLines: 5,
              maxLength: 3000,
              decoration: const InputDecoration(
                  labelText: 'Napišite komentar',
                  border: OutlineInputBorder()),
            ),
            const SizedBox(height: 8),
            SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                    onPressed: sending ? null : sendComment,
                    icon: const Icon(Icons.send),
                    label: Text(sending ? 'Slanje...' : 'Pošalji komentar'))),
          ],
          const SizedBox(height: 12),
          if (loading)
            const Center(child: CircularProgressIndicator())
          else if (commentError != null)
            Text('Komentari nijesu učitani: $commentError')
          else if (comments.isEmpty)
            const Text('Još nema komentara.')
          else
            ...comments.map((c) {
              final date = DateTime.tryParse('${c['created_at'] ?? ''}');
              return Card(
                  child: ListTile(
                leading: const CircleAvatar(
                    child: Icon(Icons.person_outline)),
                title: const Text('Čitalac',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text('${c['content'] ?? ''}'),
                trailing: date == null
                    ? null
                    : Text('${date.day}.${date.month}.${date.year}.',
                        style: const TextStyle(fontSize: 10)),
              ));
            }),
        ]),
      );
}

class MediaPage extends StatefulWidget {
  final bool video;
  const MediaPage({super.key, required this.video});
  @override
  State<MediaPage> createState() => _MediaPageState();
}
class _MediaPageState extends State<MediaPage> {
  bool loading = true;
  String? error;
  List<Map<String, dynamic>> items = [];
  @override
  void initState() { super.initState(); load(); }
  Future<void> load() async {
    setState(() { loading = true; error = null; });
    try {
      final data = await db.from('media')
        .select('id,title,media_type,file_url,created_at')
        .eq('media_type', widget.video ? 'video' : 'image')
        .order('created_at', ascending: false);
      items = (data as List).map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (e) { error = '${e}'; }
    finally { if (mounted) setState(() => loading = false); }
  }
  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (error != null) return Center(child: Text('Greška: ${error}'));
    if (items.isEmpty) return Center(child: Text(
      widget.video ? 'Video galerija je trenutno prazna.' : 'Foto galerija je trenutno prazna.'));
    if (widget.video) return ListView.builder(
      padding: const EdgeInsets.all(12), itemCount: items.length,
      itemBuilder: (context, i) {
        final item = items[i];
        return Card(child: ListTile(
          leading: const CircleAvatar(backgroundColor: red,
            child: Icon(Icons.play_arrow, color: Colors.white)),
          title: Text('${item['title'] ?? 'Video'}'),
          subtitle: const Text('YouTube / TikTok'),
          trailing: const Icon(Icons.play_circle_outline),
          onTap: () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => VideoPlayerPage(
              title: '${item['title'] ?? 'Video'}',
              url: '${item['file_url'] ?? ''}'))),
        ));
      });
    return RefreshIndicator(
      onRefresh: load,
      child: GridView.builder(
        padding: const EdgeInsets.all(8),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2, crossAxisSpacing: 8, mainAxisSpacing: 8,
          childAspectRatio: .9),
        itemCount: items.length,
        itemBuilder: (context, i) {
          final item = items[i];
          final url = '${item['file_url'] ?? ''}';
          return Card(clipBehavior: Clip.antiAlias, child: InkWell(
            onTap: () => showDialog(context: context, builder: (_) =>
              Dialog(child: InteractiveViewer(child: Image.network(url)))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: Image.network(url, fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const Icon(Icons.broken_image))),
                Padding(padding: const EdgeInsets.all(8),
                  child: Text('${item['title'] ?? ''}',
                    maxLines: 2, overflow: TextOverflow.ellipsis)),
              ]),
          ));
        }),
    );
  }
}

String? _youtubeVideoId(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null) return null;
  final host = uri.host.toLowerCase().replaceFirst('www.', '');
  if (host == 'youtu.be') {
    return uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
  }
  if (host == 'youtube.com' || host.endsWith('.youtube.com')) {
    if (uri.pathSegments.isNotEmpty &&
        (uri.pathSegments.first == 'shorts' ||
            uri.pathSegments.first == 'embed' ||
            uri.pathSegments.first == 'live') &&
        uri.pathSegments.length > 1) {
      return uri.pathSegments[1];
    }
    return uri.queryParameters['v'];
  }
  return null;
}

String? _tiktokVideoId(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null) return null;
  final host = uri.host.toLowerCase().replaceFirst('www.', '');
  if (!host.contains('tiktok.com')) return null;
  final segments = uri.pathSegments;
  final index = segments.indexOf('video');
  if (index >= 0 && index + 1 < segments.length) {
    return segments[index + 1].split('?').first;
  }
  return null;
}

class VideoPlayerPage extends StatefulWidget {
  final String title, url;
  const VideoPlayerPage({super.key, required this.title, required this.url});
  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  late final WebViewController controller;
  String? playerError;

  @override
  void initState() {
    super.initState();
    _loadPlayer();
  }

  Future<void> _loadPlayer() async {
    final raw = widget.url.trim();
    final ytId = _youtubeVideoId(raw);
    final ttId = _tiktokVideoId(raw);
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF000000))
      ..setNavigationDelegate(NavigationDelegate(
        onWebResourceError: (webError) {
          if (mounted && webError.isForMainFrame == true) {
            setState(() => playerError =
                'Video se ne može učitati: \${webError.description}');
          }
        },
      ));

    if (ytId != null) {
      final html = '''
<!DOCTYPE html>
<html>
<head>
<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0">
<meta name="referrer" content="strict-origin-when-cross-origin">
<style>
html,body{margin:0;padding:0;width:100%;height:100%;background:#000;overflow:hidden}
iframe{border:0;width:100%;height:100%}
</style>
</head>
<body>
<iframe
 src="https://www.youtube.com/embed/$ytId?playsinline=1&autoplay=1&rel=0"
 title="YouTube video player"
 allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
 referrerpolicy="strict-origin-when-cross-origin"
 allowfullscreen></iframe>
</body>
</html>''';
      await controller.loadHtmlString(html, baseUrl: 'https://com.example.bijelo_polje_sajt/');
    } else if (ttId != null) {
      final html = '''
<!DOCTYPE html>
<html>
<head>
<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0">
<style>
html,body{margin:0;padding:0;width:100%;height:100%;background:#000;overflow:hidden}
iframe{border:0;width:100%;height:100%}
</style>
</head>
<body>
<iframe
 src="https://www.tiktok.com/player/v1/$ttId?controls=1&autoplay=1"
 title="TikTok video player"
 allow="fullscreen; autoplay; encrypted-media"
 allowfullscreen></iframe>
</body>
</html>''';
      await controller.loadHtmlString(html, baseUrl: 'https://www.tiktok.com/');
    } else {
      await controller.loadRequest(Uri.parse(raw));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: Stack(
      children: [
        WebViewWidget(controller: controller),
        if (playerError != null)
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              width: double.infinity,
              color: Colors.black87,
              padding: const EdgeInsets.all(12),
              child: Text(playerError!,
                style: const TextStyle(color: Colors.white)),
            ),
          ),
      ],
    ),
  );
}

class MediaAdminPanel extends StatefulWidget {
  const MediaAdminPanel({super.key});
  @override
  State<MediaAdminPanel> createState() => _MediaAdminPanelState();
}
class _MediaAdminPanelState extends State<MediaAdminPanel> {
  final title = TextEditingController();
  final link = TextEditingController();
  final picker = ImagePicker();
  bool busy = false, loading = true;
  List<Map<String, dynamic>> items = [];
  @override
  void initState() { super.initState(); load(); }
  @override
  void dispose() { title.dispose(); link.dispose(); super.dispose(); }
  void notify(String s) {
    if (mounted) ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(s)));
  }
  Future<void> load() async {
    setState(() => loading = true);
    try {
      final rows = await db.from('media')
        .select('id,title,media_type,file_url,created_at')
        .order('created_at', ascending: false);
      items = (rows as List).map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (e) { notify('Učitavanje galerije nije uspjelo: ${e}'); }
    finally { if (mounted) setState(() => loading = false); }
  }
  bool validVideo(String value) {
    final u = Uri.tryParse(value.trim());
    if (u == null || !u.hasScheme) return false;
    final h = u.host.toLowerCase();
    return h.contains('youtube.com') || h == 'youtu.be' || h.contains('tiktok.com');
  }
  Future<void> addPhoto() async {
    if (title.text.trim().isEmpty) { notify('Unesite naslov fotografije.'); return; }
    final file = await picker.pickImage(source: ImageSource.gallery,
      imageQuality: 88, maxWidth: 2200);
    if (file == null) return;
    setState(() => busy = true);
    try {
      final ext = file.name.contains('.') ? file.name.split('.').last : 'jpg';
      final path = '${DateTime.now().millisecondsSinceEpoch}.${ext}';
      await db.storage.from('news-images').uploadBinary(path, await file.readAsBytes(),
        fileOptions: FileOptions(contentType: file.mimeType ?? 'image/jpeg'));
      final url = db.storage.from('news-images').getPublicUrl(path);
      await db.from('media').insert({
        'title': title.text.trim(), 'media_type': 'image',
        'file_url': url, 'uploaded_by': db.auth.currentUser!.id,
      });
      title.clear(); await load(); notify('Fotografija je dodata.');
    } catch (e) { notify('Dodavanje fotografije nije uspjelo: ${e}'); }
    finally { if (mounted) setState(() => busy = false); }
  }
  Future<void> addVideo() async {
    if (title.text.trim().isEmpty || !validVideo(link.text)) {
      notify('Unesite naslov i ispravan YouTube ili TikTok link.'); return;
    }
    setState(() => busy = true);
    try {
      await db.from('media').insert({
        'title': title.text.trim(), 'media_type': 'video',
        'file_url': link.text.trim(), 'uploaded_by': db.auth.currentUser!.id,
      });
      title.clear(); link.clear(); await load(); notify('Video link je dodat.');
    } catch (e) { notify('Dodavanje videa nije uspjelo: ${e}'); }
    finally { if (mounted) setState(() => busy = false); }
  }
  Future<void> edit(Map<String, dynamic> item) async {
    final t = TextEditingController(text: '${item['title'] ?? ''}');
    final u = TextEditingController(text: '${item['file_url'] ?? ''}');
    final video = item['media_type'] == 'video';
    final ok = await showDialog<bool>(context: context, builder: (ctx) =>
      AlertDialog(title: const Text('Uredi galeriju'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: t, decoration: const InputDecoration(labelText: 'Naslov')),
          if (video) TextField(controller: u,
            decoration: const InputDecoration(labelText: 'YouTube / TikTok link')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Odustani')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sačuvaj')),
        ]));
    if (ok == true && t.text.trim().isNotEmpty && (!video || validVideo(u.text))) {
      try {
        await db.from('media').update({
          'title': t.text.trim(), if (video) 'file_url': u.text.trim()
        }).eq('id', item['id']);
        await load(); notify('Stavka je izmijenjena.');
      } catch (e) { notify('Izmjena nije uspjela: ${e}'); }
    }
    t.dispose(); u.dispose();
  }
  Future<void> remove(Map<String, dynamic> item) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) =>
      AlertDialog(title: const Text('Obriši stavku'),
        content: Text('Obrisati "${item['title']}"?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Odustani')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Obriši')),
        ]));
    if (ok != true) return;
    try {
      await db.from('media').delete().eq('id', item['id']);
      await load(); notify('Stavka je obrisana.');
    } catch (e) { notify('Brisanje nije uspjelo: ${e}'); }
  }
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('FOTO I VIDEO GALERIJA',
        style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
      const SizedBox(height: 8),
      const Text('Fotografije se čuvaju u Supabase Storage-u. Video se dodaje preko linka.'),
      const SizedBox(height: 10),
      TextField(controller: title,
        decoration: const InputDecoration(labelText: 'Naslov', border: OutlineInputBorder())),
      const SizedBox(height: 8),
      FilledButton.icon(onPressed: busy ? null : addPhoto,
        icon: const Icon(Icons.add_photo_alternate), label: const Text('Dodaj fotografiju')),
      const SizedBox(height: 12),
      TextField(controller: link, keyboardType: TextInputType.url,
        decoration: const InputDecoration(labelText: 'YouTube / TikTok link',
          border: OutlineInputBorder())),
      const SizedBox(height: 8),
      FilledButton.icon(onPressed: busy ? null : addVideo,
        icon: const Icon(Icons.video_call), label: const Text('Dodaj video link')),
      if (busy) const Center(child: CircularProgressIndicator()),
      const Divider(height: 30),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        const Text('Objavljene stavke', style: TextStyle(fontWeight: FontWeight.bold)),
        IconButton(onPressed: load, icon: const Icon(Icons.refresh)),
      ]),
      if (loading) const Center(child: CircularProgressIndicator())
      else if (items.isEmpty) const Text('Galerija je prazna.')
      else ...items.map((item) => Card(child: ListTile(
        leading: Icon(item['media_type'] == 'video' ? Icons.play_circle : Icons.image,
          color: red),
        title: Text('${item['title'] ?? ''}'),
        subtitle: Text(item['media_type'] == 'video' ? 'Video link' : 'Fotografija'),
        trailing: Wrap(children: [
          IconButton(onPressed: () => edit(item), icon: const Icon(Icons.edit_outlined)),
          IconButton(onPressed: () => remove(item),
            icon: const Icon(Icons.delete_outline, color: red)),
        ]),
      ))),
    ]);
}

class AuthPage extends StatefulWidget {
  const AuthPage({super.key});
  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final email = TextEditingController();
  final password = TextEditingController();
  bool busy = false, registerMode = false;
  String? message, error;

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>?> profile() async {
    final user = db.auth.currentUser;
    if (user == null) return null;
    return await db.from('profiles').select('role, is_approved')
        .eq('id', user.id).maybeSingle();
  }

  Future<void> submit() async {
    if (!backendReady) {
      setState(() => error = 'Supabase nije podešen.');
      return;
    }
    if (email.text.trim().isEmpty || password.text.length < 6) {
      setState(() => error = 'Unesite e-mail i lozinku od najmanje 6 znakova.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
      message = null;
    });
    try {
      if (registerMode) {
        final response = await db.auth.signUp(
            email: email.text.trim(), password: password.text);
        if (response.user == null) {
          throw Exception('Registracija nije završena.');
        }
        if (response.session == null) {
          message =
              'Registracija je primljena. Provjerite e-mail ako je potvrda uključena. Nakon potvrde nalog čeka odobrenje administratora.';
        } else {
          message =
              'Registracija je uspješna. Nalog čeka odobrenje administratora.';
          await db.auth.signOut();
        }
      } else {
        await db.auth.signInWithPassword(
            email: email.text.trim(), password: password.text);
        final p = await profile();
        if (p == null) {
          await db.auth.signOut();
          throw Exception('Profil korisnika nije pronađen.');
        }
        final role = '${p['role'] ?? 'reader'}';
        final isApproved = p['is_approved'] == true;
        if (isApproved) {
          // Osiguraj da se FCM token upiše tek nakon prijave.
          try {
            final fcmToken = await FirebaseMessaging.instance.getToken();
            if (fcmToken != null) {
              await _registerDeviceToken(fcmToken);
              debugPrint('FCM token registered after sign-in.');
            }
          } catch (pushError) {
            debugPrint('FCM token save after sign-in failed: $pushError');
          }
        }
        if (!isApproved) {
          await db.auth.signOut();
          message =
              'Nalog još nije odobren. Sačekajte odobrenje administratora.';
        } else if (role == 'admin' || role == 'journalist') {
          if (!mounted) return;
          Navigator.pushReplacement(context,
              MaterialPageRoute(builder: (_) => const AdminDashboard()));
        } else {
          if (!mounted) return;

ScaffoldMessenger.of(context).showSnackBar(
  const SnackBar(
    content: Text('Prijava je uspješna. Sada možete komentarisati vijesti.'),
  ),
);

Navigator.pushReplacement(
  context,
  MaterialPageRoute(builder: (_) => const HomePage()),
);
        }
      }
    } catch (e) {
      error = 'Greška: $e';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> signOut() async {
    await db.auth.signOut();
    if (mounted) setState(() => message = 'Odjavljeni ste.');
  }

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
              child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(children: [
                    const Icon(Icons.account_circle_outlined,
                        size: 54, color: red),
                    const SizedBox(height: 8),
                    Text(registerMode ? 'Registracija čitaoca' : 'Prijava',
                        style: const TextStyle(
                            fontSize: 23, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 18),
                    TextField(
                        controller: email,
                        keyboardType: TextInputType.emailAddress,
                        decoration: const InputDecoration(
                            labelText: 'E-mail',
                            border: OutlineInputBorder())),
                    const SizedBox(height: 12),
                    TextField(
                        controller: password,
                        obscureText: true,
                        decoration: const InputDecoration(
                            labelText: 'Lozinka (najmanje 6 znakova)',
                            border: OutlineInputBorder())),
                    if (error != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(error!,
                              style: const TextStyle(color: red))),
                    if (message != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(message!,
                              style: const TextStyle(color: Colors.green))),
                    const SizedBox(height: 16),
                    SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                            onPressed: busy ? null : submit,
                            child: Text(busy
                                ? 'Sačekajte...'
                                : registerMode
                                    ? 'Registruj se'
                                    : 'Prijavi se'))),
                    TextButton(
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                  registerMode = !registerMode;
                                  error = null;
                                  message = null;
                                }),
                        child: Text(registerMode
                            ? 'Već imate nalog? Prijavite se'
                            : 'Nemate nalog? Registrujte se')),
                    if (backendReady && db.auth.currentUser != null)
                      TextButton(
                          onPressed: signOut, child: const Text('Odjavi se')),
                    const SizedBox(height: 8),
                    const Text(
                        'Novi čitaoci čekaju odobrenje administratora prije komentarisanja. Administratori i novinari se prijavljuju postojećim nalozima.',
                        textAlign: TextAlign.center,
                        style:
                            TextStyle(fontSize: 12, color: Colors.black54)),
                  ]))),
        ],
      );
}

class AdminDashboard extends StatefulWidget {
  const AdminDashboard({super.key});
  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard> {
  final title = TextEditingController(),
      summary = TextEditingController(),
      body = TextEditingController(),
      image = TextEditingController();
  bool saving = false, isAdmin = false, checking = true, usersLoading = false;
  String category = '';
  List<String> categories = [];
  List<Map<String, dynamic>> pendingUsers = [];
  String? adminError;
  String? pushDiagnostic;
  bool checkingPush = false;

  Future<void> testPushRegistration() async {
    setState(() {
      checkingPush = true;
      pushDiagnostic = 'Provjeravam Firebase token...';
    });
    try {
      final user = db.auth.currentUser;
      if (user == null) {
        throw Exception('Nema aktivne prijave. Odjavite se i prijavite ponovo.');
      }
      final session = db.auth.currentSession;
      if (mounted) {
        setState(() => pushDiagnostic =
            'USER ID: ${user.id}\n'
            'SESSION: ${session != null}\n'
            'SESSION USER ID: ${session?.user.id ?? 'NEMA'}\n'
            'ACCESS TOKEN: ${session?.accessToken.isNotEmpty == true ? 'POSTOJI' : 'NEMA'}\n'
            'Provjeravam Firebase token...');
      }
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission(alert: true, badge: true, sound: true);
      final token = await messaging.getToken();
      if (token == null || token.isEmpty) {
        throw Exception('Firebase nije vratio token. Provjeriti Firebase konfiguraciju i Google servise.');
      }
      if (mounted) setState(() => pushDiagnostic =
          'Firebase token dobijen (' + token.length.toString() + ' znakova). Pokušavam upis u Supabase...');
      await _registerDeviceToken(token);
      if (mounted) setState(() => pushDiagnostic =
          'USPJEH: token je upisan u Supabase. Dozvola: ' + settings.authorizationStatus.toString() + '.');
    } catch (e) {
      if (mounted) {
        setState(() => pushDiagnostic =
            (pushDiagnostic ?? '') + '\\nGREŠKA: ' + e.toString());
      }
    } finally {
      if (mounted) setState(() => checkingPush = false);
    }
  }

  @override
  void initState() {
    super.initState();
    verifyStaff();
    loadCategories();
  }

  Future<void> verifyStaff() async {
    try {
      final user = db.auth.currentUser;
      if (user == null) throw Exception('Nijeste prijavljeni.');
      final p = await db.from('profiles').select('role, is_approved')
          .eq('id', user.id).maybeSingle();
      final role = '${p?['role'] ?? ''}';
      final approved = p?['is_approved'] == true;
      if (!approved || (role != 'admin' && role != 'journalist')) {
        await db.auth.signOut();
        throw Exception('Nemate dozvolu za administraciju.');
      }
      isAdmin = role == 'admin';
      if (isAdmin) await loadPendingUsers();
    } catch (e) {
      adminError = '$e';
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  Future<void> loadPendingUsers() async {
    setState(() => usersLoading = true);
    try {
      final data = await db.from('profiles').select('id, role, is_approved')
          .eq('role', 'reader').eq('is_approved', false);
      pendingUsers = (data as List)
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (e) {
      adminError = 'Učitavanje korisnika nije uspjelo: $e';
    } finally {
      if (mounted) setState(() => usersLoading = false);
    }
  }

  Future<void> approve(String id) async {
    try {
      await db.rpc('approve_reader', params: {'target_user_id': id});
      await loadPendingUsers();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Čitalac je odobren.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Odobravanje nije uspjelo: $e')));
      }
    }
  }

  Future<void> loadCategories() async {
    try {
      final data = await db.from('categories').select('name').order('name');
      if (!mounted) return;
      setState(() {
        categories = (data as List)
            .map((e) => '${e['name']}')
            .where((v) => v.isNotEmpty)
            .toList();
        if (categories.isNotEmpty && !categories.contains(category)) {
          category = categories.first;
        }
      });
    } catch (_) {}
  }

  Future<void> save() async {
    if (title.text.trim().isEmpty ||
        body.text.trim().isEmpty ||
        category.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Unesite naslov, tekst i izaberite kategoriju.')));
      return;
    }
    setState(() => saving = true);
    try {
      final publishedNews = await db.from('news').insert({
        'title': title.text.trim(),
        'summary': summary.text.trim(),
        'content': body.text.trim(),
        'image_url': image.text.trim(),
        'category': category,
        'is_published': true,
        'author_id': db.auth.currentUser!.id,
        'published_at': DateTime.now().toIso8601String(),
      }).select('id, title, summary').single();
      String? pushErrorMessage;
      try {
        final pushResponse = await db.functions.invoke(
          'send-news-notification',
          body: {
            'news_id': publishedNews['id'].toString(),
            'title': publishedNews['title']?.toString() ?? title.text.trim(),
            'body': (publishedNews['summary']?.toString().trim().isNotEmpty ?? false)
                ? publishedNews['summary'].toString()
                : 'Pročitajte novu vijest na portalu Bijelo Polje sajt.',
          },
        );
        debugPrint('Push funkcija odgovorila: ${pushResponse.data}');
      } catch (pushError) {
        pushErrorMessage = pushError.toString();
        debugPrint('Vijest je objavljena, ali push nije poslat: $pushError');
      }
      title.clear();
      summary.clear();
      body.clear();
      image.clear();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 8),
            content: Text(pushErrorMessage == null
                ? 'Vijest je objavljena. Push funkcija je pozvana.'
                : 'ČLANAK OBJAVLJEN, PUSH GREŠKA: $pushErrorMessage'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Objava nije uspjela: $e')));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  void dispose() {
    title.dispose();
    summary.dispose();
    body.dispose();
    image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (checking) {
      return const Scaffold(
          body: Center(child: CircularProgressIndicator()));
    }
    if (adminError != null) {
      return Scaffold(
          appBar: AppBar(title: const Text('Administracija')),
          body: Center(
              child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(adminError!))));
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Administracija'),
        actions: [
          IconButton(
              onPressed: () async {
                await db.auth.signOut();
                if (mounted) Navigator.pop(context);
              },
              icon: const Icon(Icons.logout)),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(18), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('DIJAGNOSTIKA PUSH OBAVJEŠTENJA',
                    style: TextStyle(fontWeight: FontWeight.w900)),
                const SizedBox(height: 8),
                const Text('Provjerava Firebase token i pokušava da ga upiše u Supabase.'),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: checkingPush ? null : testPushRegistration,
                    icon: const Icon(Icons.notifications_active),
                    label: Text(checkingPush ? 'Provjera...' : 'Provjeri push token'),
                  ),
                ),
                if (pushDiagnostic != null) ...[
                  const SizedBox(height: 8),
                  SelectableText(pushDiagnostic!, style: const TextStyle(fontSize: 12)),
                ],
              ],
            ),
          ),
        ),
        if (isAdmin) ...[
          Card(child: ListTile(
            leading: const Icon(Icons.poll_outlined, color: red),
            title: const Text('Upravljanje anketama'),
            subtitle: const Text('Kreiranje i zatvaranje anketa'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PollAdminPage())),
          )),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.comment_outlined, color: red),
              title: const Text('Upravljanje komentarima',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              subtitle: const Text('Pregled i brisanje komentara čitalaca'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(
                  builder: (_) => const AdminCommentsPage())),
            ),
          ),
          const SizedBox(height: 12),
          const Text('ZAHTJEVI ZA ODOBRENJE',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          if (usersLoading)
            const Center(child: CircularProgressIndicator())
          else if (pendingUsers.isEmpty)
            const Text('Nema novih zahtjeva za odobrenje.')
          else
            ...pendingUsers.map((u) => Card(
                    child: ListTile(
                  leading: const Icon(Icons.person_outline, color: red),
                  title: Text('Čitalac • ${u['id']}'),
                  subtitle: const Text('Čeka odobrenje'),
                  trailing: FilledButton(
                      onPressed: () => approve('${u['id']}'),
                      child: const Text('Odobri')),
                ))),
          TextButton.icon(
              onPressed: loadPendingUsers,
              icon: const Icon(Icons.refresh),
              label: const Text('Osvježi zahtjeve')),
          const Divider(height: 30),
        ],
        const Text('Nova vijest',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
        const SizedBox(height: 16),
        TextField(
            controller: title,
            decoration: const InputDecoration(
                labelText: 'Naslov vijesti', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
            value: categories.contains(category) ? category : null,
            decoration: const InputDecoration(
                labelText: 'Kategorija', border: OutlineInputBorder()),
            items: categories
                .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                .toList(),
            onChanged: categories.isEmpty
                ? null
                : (v) => setState(() => category = v ?? category)),
        if (categories.isEmpty)
          const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('Nema učitanih kategorija. Provjerite tabelu categories.',
                  style: TextStyle(color: red, fontSize: 12))),
        const SizedBox(height: 12),
        TextField(
            controller: summary,
            maxLines: 2,
            decoration: const InputDecoration(
                labelText: 'Kratak opis', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(
            controller: image,
            decoration: const InputDecoration(
                labelText: 'URL naslovne fotografije',
                border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(
            controller: body,
            minLines: 8,
            maxLines: 16,
            decoration: const InputDecoration(
                labelText: 'Tekst vijesti',
                alignLabelWithHint: true,
                border: OutlineInputBorder())),
        const SizedBox(height: 16),
        FilledButton.icon(
            onPressed: saving ? null : save,
            icon: const Icon(Icons.publish),
            label: Text(saving ? 'Objavljivanje...' : 'Objavi vijest')),
      ]),
    );
  }
}


class PollsPage extends StatefulWidget {
  const PollsPage({super.key});
  @override
  State<PollsPage> createState() => _PollsPageState();
}
class _PollsPageState extends State<PollsPage> {
  bool loading = true;
  String? error;
  List<Map<String,dynamic>> polls = [];
  final Map<String,int> selected = {}, voted = {};
  final Map<String,List<int>> totals = {};
  @override
  void initState(){super.initState();load();}
  Future<void> load() async {
    setState(()=>loading=true);
    try {
      final rows=await db.from('polls').select('id,question,options').eq('is_active',true).order('created_at',ascending:false);
      polls=(rows as List).map((e)=>Map<String,dynamic>.from(e)).toList();
      for(final p in polls){
        final id=p['id'].toString();
        final opts=List<String>.from(p['options'] as List);
        final raw=await db.rpc('get_poll_results',params:{'target_poll_id':id});
        final count=List<int>.filled(opts.length,0);
        for(final row in (raw as List)){
          final i=(row['option_index'] as num).toInt();
          if(i>=0 && i<count.length) count[i]=(row['vote_count'] as num).toInt();
        }
        final user=db.auth.currentUser;
        if(user!=null){
          final mine=await db.from('poll_votes').select('option_index').eq('poll_id',id).eq('user_id',user.id).maybeSingle();
          if(mine!=null) voted[id]=(mine['option_index'] as num).toInt();
        }
        totals[id]=count;
      }
      error=null;
    }catch(e){error='Ankete nijesu dostupne. Provjerite podešavanje baze: '+e.toString();}
    finally{if(mounted)setState(()=>loading=false);}
  }
  Future<void> cast(Map<String,dynamic> p) async {
    final user=db.auth.currentUser;
    final id=p['id'].toString();
    if(user==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Za glasanje se prvo prijavite.')));return;}
    final choice=selected[id];
    if(choice==null || voted.containsKey(id))return;
    try{
      await db.from('poll_votes').insert({'poll_id':id,'user_id':user.id,'option_index':choice});
      setState(() { voted[id]=choice; totals[id]![choice]++; });
    }catch(e){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Glasanje nije uspjelo: '+e.toString())));await load();}
  }
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Ankete')),
    body:loading?const Center(child:CircularProgressIndicator()):
      error!=null?Center(child:Padding(padding:const EdgeInsets.all(20),child:Text(error!))):
      polls.isEmpty?const Center(child:Text('Trenutno nema aktivnih anketa.')):
      RefreshIndicator(onRefresh:load,child:ListView(padding:const EdgeInsets.all(16),children:[
        const Text('PITANJE DANA',style:TextStyle(color:red,fontWeight:FontWeight.w900)),
        ...polls.map((p){
          final id=p['id'].toString();
          final opts=List<String>.from(p['options'] as List);
          final counts=totals[id]??List<int>.filled(opts.length,0);
          final sum=counts.fold<int>(0,(a,b)=>a+b);
          final hasVoted=voted.containsKey(id);
          return Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(p['question'].toString(),style:const TextStyle(fontSize:19,fontWeight:FontWeight.w900)),
            if(!hasVoted)...[
              ...List.generate(opts.length,(i)=>RadioListTile<int>(
                contentPadding:EdgeInsets.zero,value:i,groupValue:selected[id],activeColor:red,title:Text(opts[i]),
                onChanged:(v)=>setState(()=>selected[id]=v!))),
              SizedBox(width:double.infinity,child:FilledButton(onPressed:()=>cast(p),child:const Text('GLASAJ'))),
            ]else...[
              const Text('REZULTATI GLASANJA',style:TextStyle(color:red,fontWeight:FontWeight.bold)),
              ...List.generate(opts.length,(i){
                final pct=sum==0?0:(counts[i]*100/sum).round();
                return Padding(padding:const EdgeInsets.symmetric(vertical:6),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Row(children:[Expanded(child:Text(opts[i])),Text(pct.toString()+'% ('+counts[i].toString()+')')]),
                  LinearProgressIndicator(value:sum==0?0:counts[i]/sum,color:red),
                ]));
              }),
              Text('Ukupno glasova: '+sum.toString()),
            ],
          ])));
        }),
      ])),
  );
}

class PollAdminPage extends StatefulWidget {
  const PollAdminPage({super.key});
  @override
  State<PollAdminPage> createState()=>_PollAdminPageState();
}
class _PollAdminPageState extends State<PollAdminPage>{
  final question=TextEditingController();
  final options=[TextEditingController(),TextEditingController()];
  List<Map<String,dynamic>> polls=[];
  bool loading=true,saving=false;
  String? error;
  @override
  void initState(){super.initState();load();}
  @override
  void dispose(){question.dispose();for(final c in options){c.dispose();}super.dispose();}
  Future<void> load()async{
    setState(()=>loading=true);
    try{
      final rows=await db.from('polls').select('id,question,is_active').order('created_at',ascending:false);
      polls=(rows as List).map((e)=>Map<String,dynamic>.from(e)).toList();error=null;
    }catch(e){error='Tabela anketa nije podešena u bazi: '+e.toString();}
    finally{if(mounted)setState(()=>loading=false);}
  }
  void note(String m)=>ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(m)));
  Future<void> create()async{
    final q=question.text.trim();
    final opts=options.map((c)=>c.text.trim()).where((v)=>v.isNotEmpty).toList();
    if(q.isEmpty||opts.length<2){note('Unesite pitanje i najmanje dva odgovora.');return;}
    setState(()=>saving=true);
    try{
      await db.from('polls').insert({'question':q,'options':opts,'is_active':true,'created_by':db.auth.currentUser!.id});
      question.clear();for(final c in options){c.clear();}await load();note('Anketa je objavljena.');
    }catch(e){note('Objava nije uspjela: '+e.toString());}
    finally{if(mounted)setState(()=>saving=false);}
  }
  Future<void> toggle(Map<String,dynamic> p)async{
    try{await db.from('polls').update({'is_active':!(p['is_active']==true)}).eq('id',p['id']);await load();}
    catch(e){note('Izmjena nije uspjela: '+e.toString());}
  }
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Upravljanje anketama')),
    body:ListView(padding:const EdgeInsets.all(16),children:[
      const Text('NOVA ANKETA',style:TextStyle(fontSize:20,fontWeight:FontWeight.w900)),
      TextField(controller:question,decoration:const InputDecoration(labelText:'Pitanje',border:OutlineInputBorder())),
      const SizedBox(height:8),
      ...List.generate(options.length,(i)=>Padding(padding:const EdgeInsets.only(bottom:8),child:TextField(controller:options[i],decoration:InputDecoration(labelText:'Odgovor '+(i+1).toString(),border:const OutlineInputBorder())))),
      if(options.length<6)TextButton.icon(onPressed:()=>setState(()=>options.add(TextEditingController())),icon:const Icon(Icons.add),label:const Text('Dodaj odgovor')),
      FilledButton(onPressed:saving?null:create,child:Text(saving?'Objavljivanje...':'Objavi anketu')),
      const Divider(height:30),
      const Text('POSTOJEĆE ANKETE',style:TextStyle(fontWeight:FontWeight.w900,fontSize:18)),
      if(loading)const Center(child:CircularProgressIndicator()) else if(error!=null)Text(error!) else
      ...polls.map((p)=>Card(child:ListTile(
        title:Text(p['question'].toString()),subtitle:Text(p['is_active']==true?'Aktivna':'Zatvorena'),
        trailing:IconButton(onPressed:()=>toggle(p),icon:Icon(p['is_active']==true?Icons.pause_circle:Icons.play_circle)),
      ))),
    ]),
  );
}

class NewsSearch extends SearchDelegate {
  final List<NewsItem> items;
  NewsSearch(this.items);
  @override
  List<Widget>? buildActions(BuildContext context) => [
        IconButton(onPressed: () => query = '', icon: const Icon(Icons.clear))
      ];
  @override
  Widget? buildLeading(BuildContext context) => IconButton(
      onPressed: () => close(context, null),
      icon: const Icon(Icons.arrow_back));
  @override
  Widget buildResults(BuildContext context) => _results(context);
  @override
  Widget buildSuggestions(BuildContext context) => _results(context);
  Widget _results(BuildContext context) {
    final found = items
        .where((n) => n.title.toLowerCase().contains(query.toLowerCase()))
        .toList();
    return ListView(
        children: found
            .map((n) => ListTile(
                  title: Text(n.title),
                  subtitle: Text(n.category),
                  onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => NewsDetailPage(item: n))),
                ))
            .toList());
  }
}

class SetupNotice extends StatelessWidget {
  const SetupNotice({super.key});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.black12)),
        child: const Column(children: [
          Icon(Icons.cloud_off, color: red, size: 38),
          SizedBox(height: 8),
          Text('Povezivanje portala je sljedeći korak',
              style: TextStyle(fontWeight: FontWeight.bold)),
          SizedBox(height: 5),
          Text(
              'Kada se podesi baza podataka, ovdje će se automatski prikazivati četiri najnovije vijesti.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black54)),
        ]),
      );
}

class ErrorNotice extends StatelessWidget {
  final String title, details;
  final VoidCallback onRetry;
  const ErrorNotice(
      {super.key,
      required this.title,
      required this.details,
      required this.onRetry});
  @override
  Widget build(BuildContext context) => Card(
        color: const Color(0xFFFFF3F3),
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          color: red, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 8),
                  SelectableText(details,
                      style: const TextStyle(fontSize: 12)),
                  const SizedBox(height: 8),
                  Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                          onPressed: onRetry,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Pokušaj ponovo'))),
                ])),
      );
}

class EmptyNotice extends StatelessWidget {
  final String text;
  const EmptyNotice({super.key, required this.text});
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.all(20),
      child: Center(
          child: Text(text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.black54))));
}


class AdminCommentsPage extends StatefulWidget {
  const AdminCommentsPage({super.key});

  @override
  State<AdminCommentsPage> createState() => _AdminCommentsPageState();
}

class _AdminCommentsPageState extends State<AdminCommentsPage> {
  bool loading = true;
  String? error;
  List<Map<String, dynamic>> comments = [];
  Map<String, String> newsTitles = {};

  @override
  void initState() {
    super.initState();
    loadComments();
  }

  Future<void> loadComments() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final user = db.auth.currentUser;
      if (user == null) throw Exception('Nijeste prijavljeni.');
      final profile = await db.from('profiles')
          .select('role, is_approved').eq('id', user.id).maybeSingle();
      if (profile?['role'] != 'admin' || profile?['is_approved'] != true) {
        throw Exception('Samo administrator može upravljati komentarima.');
      }

      final data = await db.from('comments')
          .select('id, news_id, user_id, content, created_at')
          .order('created_at', ascending: false)
          .limit(500);
      final rows = (data as List)
          .map((e) => Map<String, dynamic>.from(e)).toList();
      final ids = rows.map((e) => e['news_id']).where((e) => e != null)
          .map((e) => e.toString()).toSet().toList();
      final Map<String, String> titles = {};
      if (ids.isNotEmpty) {
        final news = await db.from('news').select('id, title').inFilter('id', ids);
        for (final item in (news as List)) {
          titles['${item['id']}'] = '${item['title'] ?? 'Vijest'}';
        }
      }
      if (!mounted) return;
      setState(() {
        comments = rows;
        newsTitles = titles;
      });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> deleteComment(Map<String, dynamic> comment) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Obrisati komentar?'),
        content: const Text('Ova radnja se ne može poništiti.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Odustani')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Obriši')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await db.from('comments').delete().eq('id', comment['id']);
      if (!mounted) return;
      setState(() => comments.removeWhere((c) => c['id'] == comment['id']));
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Komentar je obrisan.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Brisanje nije uspjelo: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Upravljanje komentarima'),
        actions: [
          IconButton(onPressed: loadComments, icon: const Icon(Icons.refresh),
              tooltip: 'Osvježi'),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
              ? Center(child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text('Komentari nijesu učitani: $error')))
              : comments.isEmpty
                  ? const Center(child: Text('Još nema komentara.'))
                  : ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: comments.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final c = comments[index];
                        final created = DateTime.tryParse(
                            '${c['created_at'] ?? ''}')?.toLocal();
                        final dateText = created == null ? 'Datum nije dostupan'
                            : '${created.day.toString().padLeft(2, '0')}.${created.month.toString().padLeft(2, '0')}.${created.year}. ${created.hour.toString().padLeft(2, '0')}:${created.minute.toString().padLeft(2, '0')}';
                        final title = newsTitles['${c['news_id']}'] ??
                            'Vijest nije pronađena';
                        return Card(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(title, style: const TextStyle(
                                    fontWeight: FontWeight.bold)),
                                const SizedBox(height: 6),
                                Text('${c['content'] ?? ''}'),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(child: Text(dateText,
                                        style: Theme.of(context).textTheme.bodySmall)),
                                    IconButton(
                                      onPressed: () => deleteComment(c),
                                      icon: const Icon(Icons.delete_outline, color: red),
                                      tooltip: 'Obriši komentar',
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
    );
  }
}
