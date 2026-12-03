import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/app.dart';
import 'core/config/app_environment.dart';
import 'core/errors/app_error_handler.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    await Firebase.initializeApp();
    final pkg = await PackageInfo.fromPlatform();
    AppErrorHandler.markCrashlyticsReady(
      appVersion: '${pkg.version}+${pkg.buildNumber}',
    );
    await FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(
      !kDebugMode,
    );
    FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;
    PlatformDispatcher.instance.onError = (error, stack) {
      AppErrorHandler.reportError(
        error,
        stack,
        operation: 'uncaught_async',
        fatal: true,
      );
      return true;
    };
  } catch (e, st) {
    debugPrint('Firebase/Crashlytics init skipped: $e\n$st');
  }

  if (AppEnvironment.cloudConfigured) {
    await Supabase.initialize(
      url: AppEnvironment.supabaseUrl,
      publishableKey: AppEnvironment.supabasePublishableKey,
    );
  }
  runApp(const ProviderScope(child: OneBillApp()));
}
