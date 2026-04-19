import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:google_fonts/google_fonts.dart';

// We will create these files next
import 'screens/induction_screen.dart';
import 'screens/agaah_station.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  // Load environment variables
  await dotenv.load(fileName: ".env");

  // Initialize Supabase
  await Supabase.initialize(
    url: dotenv.env['SUPABASE_URL']!,
    anonKey: dotenv.env['SUPABASE_ANON_KEY']!,
  );

  runApp(const AgaahLab());
}

class AgaahLab extends StatelessWidget {
  const AgaahLab({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Agaah Lab',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        scaffoldBackgroundColor: const Color(0xFFF5F7F2), // Paper White
        textTheme: GoogleFonts.robotoMonoTextTheme(),     // Technical Data Font
        primaryColor: const Color(0xFF1A1A1A),           // Charcoal
        dividerColor: const Color(0xFF1A1A1A),
        
        // Clinical Button Theme
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF1A1A1A),
            foregroundColor: const Color(0xFFF5F7F2),
            shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero), // Sharp edges
            textStyle: GoogleFonts.robotoMono(fontWeight: FontWeight.bold),
          ),
        ),
      ),
      // Logic Gate: Check if user is logged in
      home: Supabase.instance.client.auth.currentUser == null 
          ? const InductionScreen() 
          : const AgaahStation(),
    );
  }
}