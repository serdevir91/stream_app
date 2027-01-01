import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../i18n/app_text.dart';
import '../settings/app_settings_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/brand.dart';

class OnboardingTutorialDialog extends ConsumerStatefulWidget {
  const OnboardingTutorialDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => const OnboardingTutorialDialog(),
    );
  }

  @override
  ConsumerState<OnboardingTutorialDialog> createState() =>
      _OnboardingTutorialDialogState();
}

class _OnboardingTutorialDialogState
    extends ConsumerState<OnboardingTutorialDialog> {
  final PageController _pageController = PageController();
  int _currentPage = 0;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _finishTutorial() {
    final settings = ref.read(appSettingsProvider);
    ref
        .read(appSettingsProvider.notifier)
        .saveSettings(settings.copyWith(hasSeenTutorial: true));
    Navigator.of(context, rootNavigator: true).pop();
  }

  @override
  Widget build(BuildContext context) {
    final text = ref.watch(appTextProvider);
    final isTr = text.languageCode == 'tr';
    final isAr = text.languageCode == 'ar';
    final isFa = text.languageCode == 'fa';

    String pick(String en, String tr, String ar, String fa) =>
        isTr ? tr : isAr ? ar : isFa ? fa : en;

    final slides = [
      _TutorialSlideData(
        icon: Icons.subtitles_rounded,
        color: AppColors.amber,
        title: pick('Subtitles in time', 'Zamanında altyazı', 'ترجمة متزامنة', 'زیرنویس هماهنگ'),
        description: pick('The player finds a subtitle in your language, listens to the sound and lines the two up. You can still move it by hand.', 'Oynatıcı dilinizde altyazı bulur, sesi dinler ve ikisini eşler. İsterseniz elle de kaydırabilirsiniz.', 'يجد المشغل ترجمة بلغتك ويستمع إلى الصوت ليطابقها معه. ويمكنك ضبطها يدوياً أيضاً.', 'پخش‌کننده زیرنویس زبان شما را پیدا می‌کند، به صدا گوش می‌دهد و آن‌ها را هماهنگ می‌کند. تنظیم دستی هم ممکن است.'),
      ),
      _TutorialSlideData(
        icon: Icons.video_file_rounded,
        color: AppColors.ember,
        title: pick('Your own videos', 'Kendi videolarınız', 'مقاطعك الخاصة', 'ویدیوهای خودتان'),
        description: pick('Open a file from your device or a video link from the button at the top of Home. Quality and speed are one tap away.', 'Ana sayfanın üstündeki düğmeyle cihazınızdan dosya veya bir video bağlantısı açın. Kalite ve hız tek dokunuş uzakta.', 'افتح ملفاً من جهازك أو رابط فيديو من الزر أعلى الصفحة الرئيسية. الجودة والسرعة بلمسة واحدة.', 'از دکمه بالای صفحه اصلی، فایل دستگاه یا پیوند ویدیو را باز کنید. کیفیت و سرعت با یک لمس در دسترس است.'),
      ),
      _TutorialSlideData(
        icon: Icons.playlist_play_rounded,
        color: AppColors.coral,
        title: pick('Carry on where you stopped', 'Kaldığınız yerden devam', 'تابع من حيث توقفت', 'ادامه از همان‌جا'),
        description: pick('Home keeps your place in every film. When a season ends, the next one is ready.', 'Ana sayfa her filmde yerinizi tutar. Sezon bitince sıradaki sezon hazırdır.', 'تحفظ الصفحة الرئيسية موضعك في كل فيلم. وعند انتهاء الموسم يكون التالي جاهزاً.', 'صفحه اصلی جای شما را در هر فیلم نگه می‌دارد. با پایان فصل، فصل بعد آماده است.'),
      ),
      _TutorialSlideData(
        icon: Icons.style_rounded,
        color: AppColors.good,
        title: pick('Find something new', 'Yeni bir şey keşfedin', 'اكتشف الجديد', 'چیز تازه‌ای پیدا کنید'),
        description: pick('Swipe cards in Discover: right for watched, left for your list. Filter by genre and rating.', 'Keşfet kartlarını kaydırın: sağa izledim, sola listeme ekle. Türe ve puana göre süzün.', 'اسحب البطاقات: يميناً لما شاهدته ويساراً لقائمتك. ويمكنك التصفية حسب النوع والتقييم.', 'کارت‌ها را بکشید: راست برای دیده‌شده، چپ برای فهرست شما. بر پایه ژانر و امتیاز فیلتر کنید.'),
      ),
    ];

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dialogBg = isDark ? AppColors.ink1 : Colors.white;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      backgroundColor: dialogBg,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 540),
        child: Column(
          children: [
            // Top Bar with Skip Button
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const BrandMark(size: 28),
                      const SizedBox(width: 8),
                      Text(
                        'Stream App',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: _finishTutorial,
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    child: Text(
                      isTr
                          ? 'Atla'
                          : isAr
                              ? 'تخطي'
                              : isFa
                                  ? 'رد کردن'
                                  : 'Skip',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),

            // PageView Content
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: slides.length,
                onPageChanged: (idx) {
                  setState(() {
                    _currentPage = idx;
                  });
                },
                itemBuilder: (context, idx) {
                  final slide = slides[idx];
                  // Scrolls on a phone held sideways.
                  return Center(
                    child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 90,
                          height: 90,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: slide.color.withValues(alpha: 0.15),
                            border: Border.all(
                              color: slide.color.withValues(alpha: 0.4),
                              width: 2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: slide.color.withValues(alpha: 0.25),
                                blurRadius: 24,
                                spreadRadius: 4,
                              ),
                            ],
                          ),
                          child: Icon(
                            slide.icon,
                            color: slide.color,
                            size: 46,
                          ),
                        ),
                        const SizedBox(height: 24),
                        Text(
                          slide.title,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          slide.description,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.45,
                            color: isDark ? Colors.white70 : Colors.black54,
                          ),
                        ),
                      ],
                    ),
                    ),
                  );
                },
              ),
            ),

            // Indicator Dots & Navigation Buttons
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                children: [
                  // Dots
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(
                      slides.length,
                      (index) => AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: _currentPage == index ? 22 : 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: _currentPage == index
                              ? Theme.of(context).colorScheme.primary
                              : (isDark ? Colors.white24 : Colors.black12),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Bottom buttons
                  Row(
                    children: [
                      if (_currentPage > 0)
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () {
                              _pageController.previousPage(
                                duration: const Duration(milliseconds: 300),
                                curve: Curves.easeInOut,
                              );
                            },
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              side: BorderSide(
                                color: isDark ? Colors.white24 : Colors.black12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: Text(
                              isTr
                                  ? 'Geri'
                                  : isAr
                                      ? 'السابق'
                                      : isFa
                                          ? 'قبلی'
                                          : 'Back',
                              style: TextStyle(
                                color: isDark ? Colors.white70 : Colors.black87,
                              ),
                            ),
                          ),
                        ),
                      if (_currentPage > 0) const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton(
                          onPressed: () {
                            if (_currentPage < slides.length - 1) {
                              _pageController.nextPage(
                                duration: const Duration(milliseconds: 300),
                                curve: Curves.easeInOut,
                              );
                            } else {
                              _finishTutorial();
                            }
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor:
                                Theme.of(context).colorScheme.primary,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: Text(
                            _currentPage == slides.length - 1
                                ? (isTr
                                    ? 'Hemen Başla'
                                    : isAr
                                        ? 'ابدأ الآن'
                                        : isFa
                                            ? 'شروع کنید'
                                            : 'Get Started')
                                : (isTr
                                    ? 'İleri'
                                    : isAr
                                        ? 'التالي'
                                        : isFa
                                            ? 'بعدی'
                                            : 'Next'),
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TutorialSlideData {
  final IconData icon;
  final Color color;
  final String title;
  final String description;

  const _TutorialSlideData({
    required this.icon,
    required this.color,
    required this.title,
    required this.description,
  });
}
