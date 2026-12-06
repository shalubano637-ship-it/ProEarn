import 'package:proearn/firebase_user_compat.dart';

import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'fcm_service.dart';

import 'models.dart';
import 'service.dart';
import 'navigation_shell.dart';
import 'profile_setup_page.dart';
import 'chest_timer_service.dart';
import 'dart:async';
import 'theme/theme.dart';
import 'legal_text.dart';
import 'utils/friendly_error.dart';

const String _supabaseProjectUrl = String.fromEnvironment(
  'SUPABASE_URL',
  defaultValue: 'https://mltvpfqfhbhgkejcjpmq.supabase.co',
);
const String _supabasePublishableKey = String.fromEnvironment(
  'SUPABASE_ANON_KEY',
  defaultValue: 'sb_publishable_3c2SHzm3Y8u_pjbmpWNSXw_5Rwkn5b_',
);

/// These two endpoints intentionally run before Firebase sign-in:
/// - firebase-auth-provision creates the email/password user server-side.
/// - firebase-google-bridge verifies a Google ID token and returns a Firebase custom token.
///
/// Do not call them through Supabase.instance.client because that client's
/// accessToken callback is the Firebase session bridge. A pre-auth request
/// must not ask Firebase for a current-user ID token.
Future<Map<String, dynamic>> _invokePreAuthFunction(
  String functionName,
  Map<String, dynamic> body,
) async {
  final uri = Uri.parse(
    '$_supabaseProjectUrl/functions/v1/$functionName',
  );

  final response = await http
      .post(
        uri,
        headers: {
          'apikey': _supabasePublishableKey,
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode(body),
      )
      .timeout(const Duration(seconds: 35));

  dynamic decoded;
  try {
    decoded = response.body.isEmpty ? <String, dynamic>{} : jsonDecode(response.body);
  } catch (_) {
    decoded = <String, dynamic>{'error': 'Authentication service returned an invalid response.'};
  }

  if (response.statusCode < 200 || response.statusCode >= 300) {
    final message = decoded is Map
        ? decoded['error']?.toString() ?? decoded['message']?.toString()
        : null;
    throw StateError(
      message?.isNotEmpty == true
          ? message!
          : 'Authentication service failed (HTTP ${response.statusCode}).',
    );
  }

  if (decoded is! Map) {
    throw StateError('Authentication service returned an invalid response.');
  }
  return Map<String, dynamic>.from(decoded);
}

class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> with SingleTickerProviderStateMixin {
  late AnimationController controller;
  late Animation<double> opacityAnimation;
  String splashText = "PROMPT";

  @override
  void initState() {
    super.initState(); // Sahi tareeqa super call karne ka
    
    _checkUserDocument();

    controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );

    opacityAnimation = Tween<double>(begin: 0, end: 1).animate(controller);
    controller.forward();

    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() {
          splashText = "ProSN";
        });
      }
    });

    Future.delayed(const Duration(seconds: 4), () async {
      if (mounted) {
        var user = FirebaseAuth.instance.currentUser;

        if (user != null) {
          try {
            // Validate and refresh the persisted Firebase session before any
            // Supabase/RLS request is made with its ID token.
            await user.getIdToken(true);
            await user.reload();
            user = FirebaseAuth.instance.currentUser;
          } on FirebaseAuthException catch (error) {
            const invalidSessionCodes = {
              'user-token-expired',
              'invalid-user-token',
              'user-disabled',
              'user-not-found',
            };
            if (invalidSessionCodes.contains(error.code)) {
              await FirebaseAuth.instance.signOut();
              if (!mounted) return;
              Navigator.pushReplacement(
                context,
                MaterialPageRoute(builder: (_) => const LoginPage(sessionExpiredMessage: true)),
              );
              return;
            }
            debugPrint('Firebase session validation failed: ${error.code}');
          }
        }

        if (user != null && user.emailVerified) {
          try {
            final profile = await Supabase.instance.client
                .from(kUsersCollection)
                .select('profileSetupCompleted')
                .eq('uid', user.uid)
                .maybeSingle();
            if (profile != null && profile['profileSetupCompleted'] == false) {
              if (!mounted) return;
              Navigator.pushReplacement(
                context,
                MaterialPageRoute(builder: (_) => const ProfileSetupPage()),
              );
              return;
            }
          } catch (error) {
            debugPrint('Profile setup status check failed: $error');
          }

          final termsOk = await _ensureCurrentTermsAccepted(user.uid);
          if (!mounted) return;
          if (!termsOk) {
            await FcmService.signOutAndUnlink();
            if (!mounted) return;
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (_) => const LoginPage()),
            );
            return;
          }

          final banned = await isCurrentUserBanned();
          if (!mounted) return;
          if (banned) {
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (_) => const LoginPage(bannedMessage: true)),
            );
            return;
          }

          await ensureUserDocumentExists();
          await FcmService.syncForCurrentUser();
          if (!mounted) return;
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => const MainNavigationScreen()),
          );
        } else {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => const LoginPage()),
          );
        }
      }
    });
  }

  Future<bool> _ensureCurrentTermsAccepted(String uid) async {
    final row = await Supabase.instance.client
        .from(kUsersCollection)
        .select('termsAcceptedAt,termsVersion')
        .eq('uid', uid)
        .maybeSingle();

    if (row != null &&
        row['termsAcceptedAt'] != null &&
        row['termsVersion'] == kCurrentTermsVersion) {
      return true;
    }

    if (!mounted) return false;
    var accepted = false;
    accepted = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) {
            return AlertDialog(
              title: const Text('Updated Terms & Safety Rules'),
              content: SizedBox(
                width: double.maxFinite,
                height: 420,
                child: SingleChildScrollView(
                  child: Text(
                    '$kTermsAndConditionsText\n\n$kCommunityGuidelinesText\n\n$kChildSafetyStandardsText',
                    style: const TextStyle(height: 1.45),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Sign out'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Agree & Continue'),
                ),
              ],
            );
          },
        ) ??
        false;

    if (!accepted) return false;

    await Supabase.instance.client
        .from(kUsersCollection)
        .update({
          'termsAcceptedAt': DateTime.now().toUtc().toIso8601String(),
          'termsVersion': kCurrentTermsVersion,
        })
        .eq('uid', uid);
    return true;
  }

  Future<void> _checkUserDocument() async {
    await ensureUserDocumentExists();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: Center(
        child: FadeTransition(
          opacity: opacityAnimation,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 800),
            child: Text(
              splashText,
              key: ValueKey(splashText),
              style: AppTextStyles.displayLarge.copyWith(
                color: theme.colorScheme.onSurface,
                letterSpacing: 2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

      
class LoginPage extends StatefulWidget {
  final bool bannedMessage;
  final bool sessionExpiredMessage;
  const LoginPage({super.key, this.bannedMessage = false, this.sessionExpiredMessage = false});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  bool isLogin = true;
  bool hidePassword = true;
  bool hideConfirmPassword = true;
  bool acceptTerms = false;
  bool showTerms = false;
  bool showResetFields = false;
  bool isSendingReset = false;
  bool resetLinkSent = false;
  bool isGoogleAuthStarting = false;
  final TextEditingController resetEmailController = TextEditingController();
  final TextEditingController signupUsername = TextEditingController();
  final TextEditingController emailController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  final TextEditingController confirmPasswordController = TextEditingController();
  final TextEditingController usernameController = TextEditingController();
  final TextEditingController referralCodeController = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.bannedMessage || widget.sessionExpiredMessage) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(widget.bannedMessage
                ? "Your account has been suspended by admin."
                : "Your session expired. Please sign in again."),
            backgroundColor: AppColors.error,
            duration: const Duration(seconds: 5),
          ),
        );
      });
    }
  }

  @override
  void dispose() {
    resetEmailController.dispose();
    signupUsername.dispose();
    emailController.dispose();
    passwordController.dispose();
    confirmPasswordController.dispose();
    usernameController.dispose();
    referralCodeController.dispose();
    super.dispose();
  }

  Future<void> sendResetLink() async {
    final email = resetEmailController.text.trim();
    if (email.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Please enter your email!")),
      );
      return;
    }

    setState(() => isSendingReset = true);

    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      if (!mounted) return;
      setState(() {
        isSendingReset = false;
        resetLinkSent = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        isSendingReset = false;
        resetLinkSent = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyErrorMessage(
            e,
            fallback: "We couldn’t send the reset link. Check your connection and try again.",
          )),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> handleGoogleAuth() async {
    if (!acceptTerms) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Accept Terms & Privacy Policy")),
      );
      return;
    }
    setState(() => isGoogleAuthStarting = true);
    try {
      final google = GoogleSignIn(
        serverClientId: '449305618154-ii2bo0jsf8ner0oa4f6lv4eo3q4slft0.apps.googleusercontent.com',
      );
      await google.signOut();
      final account = await google.signIn();
      if (account == null) {
        if (mounted) setState(() => isGoogleAuthStarting = false);
        return;
      }
      final googleAuth = await account.authentication;
      final googleIdToken = googleAuth.idToken;
      if (googleIdToken == null || googleIdToken.isEmpty) {
        throw StateError('Google did not return a verifiable ID token.');
      }
      final bridge = await _invokePreAuthFunction(
        'firebase-google-bridge',
        {
          'googleIdToken': googleIdToken,
          'termsAcceptedAt': DateTime.now().toUtc().toIso8601String(),
          'termsVersion': kCurrentTermsVersion,
          'isSignUp': !isLogin,
          'referralCode': isLogin ? '' : referralCodeController.text.trim().toUpperCase(),
        },
      );
      final customToken = bridge['customToken']?.toString();
      if (customToken == null || customToken.isEmpty) {
        throw StateError('Secure Firebase identity bridge did not return a token.');
      }
      await FirebaseAuth.instance.signInWithCustomToken(customToken);
      final firebaseUser = FirebaseAuth.instance.currentUser;
      if (firebaseUser == null) {
        throw StateError('Firebase did not restore the Google account session.');
      }
      await firebaseUser.getIdToken(true);
      try {
        final googleCredential = GoogleAuthProvider.credential(
          idToken: googleIdToken,
          accessToken: googleAuth.accessToken,
        );
        await firebaseUser.linkWithCredential(googleCredential);
      } on FirebaseAuthException catch (error) {
        if (error.code != 'provider-already-linked') rethrow;
      }
      final needsProfileSetup = bridge['needsProfileSetup'] == true;
      if (mounted) setState(() => isGoogleAuthStarting = false);
      await FcmService.syncForCurrentUser();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (_) => needsProfileSetup
              ? const ProfileSetupPage()
              : const SplashPage(),
        ),
        (route) => false,
      );
    } on FunctionException catch (e) {
      if (!mounted) return;
      setState(() => isGoogleAuthStarting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyErrorMessage(
          e,
          fallback: "We couldn’t sign you in with Google. Please try again.",
        ))),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => isGoogleAuthStarting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyErrorMessage(
          e,
          fallback: "We couldn’t sign you in with Google. Please try again.",
        ))),
      );
    }
  }

  Future<void> handleAuth() async {
    final email = emailController.text.trim();
    final password = passwordController.text.trim();

    if (!acceptTerms) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Accept Terms & Privacy Policy")),
      );
      return;
    }

    if (email.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Fill all fields")),
      );
      return;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator(color: AppColors.accent)),
    );

    if (isLogin) {
              
      try {
        final credential = await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: email,
          password: password,
        );
        final signedInUser = credential.user;
        await signedInUser?.getIdToken(true);
        await signedInUser?.reload();
        final refreshedUser = FirebaseAuth.instance.currentUser;
        if (signedInUser != null) {

        }

        if (mounted) Navigator.pop(context); // Close Loader

        if (refreshedUser != null && !refreshedUser.emailVerified) {
          if (mounted) {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => VerifyEmailPage(email: email, password: password),
              ),
            );
          }
        } else {
          final banned = await isCurrentUserBanned();
          if (!mounted) return;
          if (banned) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text("Your account has been suspended by admin."),
                backgroundColor: AppColors.error,
              ),
            );
            return;
          }

          currentUserEmail = email;
          currentUserName = email.split("@")[0];
          currentUserId = signedInUser!.uid;
          chestTimerService.initialize();
          loadUserDataOnStartup();

          // Ask for notification permission immediately after successful login.
          await FcmService.enableForCurrentUser();
          if (mounted) {
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (_) => const MainNavigationScreen()),
                );
}
        }
      } on FirebaseAuthException catch (e) {
        if (mounted) Navigator.pop(context); // Close Loader

        String errorMessage = friendlyErrorMessage(e, fallback: "We couldn’t sign you in. Please check your details and try again.");

        if (e.code == 'user-not-found' ||
            e.code == 'wrong-password' ||
            e.code == 'invalid-credential') {
          errorMessage = "The email or password is incorrect. Check your details and try again.";
        }

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(errorMessage), backgroundColor: AppColors.error),
          );
        }
      } catch (e) {
        if (mounted) Navigator.pop(context); // Close Loader
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(friendlyErrorMessage(e, fallback: "We couldn’t sign you in. Please try again."))),
          );
        }
      }
    } else {
      final signupUsername = usernameController.text.trim();
      if (signupUsername.isEmpty) {
        if (mounted) Navigator.pop(context); // Close Loader
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Please enter a username")),
          );
        }
        return;
      }
      
      if (password != confirmPasswordController.text) {
        if (mounted) Navigator.pop(context); // Close Loader
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Passwords do not match")),
          );
        }
        return;
      }

      try {
        await _invokePreAuthFunction(
          'firebase-auth-provision',
          {
            'email': email,
            'password': password,
            'username': signupUsername,
            'termsAcceptedAt': DateTime.now().toUtc().toIso8601String(),
            'termsVersion': kCurrentTermsVersion,
            'referralCode': referralCodeController.text.trim().toUpperCase(),
          },
        );
        final credential = await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: email,
          password: password,
        );
        await credential.user?.sendEmailVerification();

        if (mounted) Navigator.pop(context); // Close Loader

        if (mounted) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => VerifyEmailPage(
                email: email,
                password: password,
              ),
            ),
          );
        }
      } on FirebaseAuthException catch (e) {
        if (mounted) Navigator.pop(context); // Close Loader
        String errorMessage = friendlyErrorMessage(e, fallback: "We couldn’t create your account. Please try again.");
        if (e.code == 'email-already-in-use') {
          errorMessage = "An account with this email already exists. Try signing in instead.";
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(errorMessage), backgroundColor: AppColors.error),
          );
        }
      } catch (e) {
        if (mounted) Navigator.pop(context); // Close Loader
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(friendlyErrorMessage(e, fallback: "We couldn’t create your account. Please try again."))),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(25),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text("ProSN", style: AppTextStyles.displayLarge.copyWith(color: theme.colorScheme.onSurface, letterSpacing: 2)),
                const SizedBox(height: 10),
                Text(isLogin ? "Login to continue" : "Create new account"),
                const SizedBox(height: 40),
                if (!isLogin) ...[
                  TextField(
                    controller: usernameController,
                    decoration: const InputDecoration(hintText: "Username"),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: referralCodeController,
                    textCapitalization: TextCapitalization.characters,
                    maxLength: 6,
                    decoration: const InputDecoration(
                      hintText: "Referral Code (optional)",
                      counterText: "",
                    ),
                  ),
                  const SizedBox(height: 20),
                ],
                TextField(
                  controller: emailController,
                  decoration: const InputDecoration(hintText: "Email"),
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: passwordController,
                  obscureText: hidePassword,
                  decoration: InputDecoration(
                    hintText: "Password",
                    suffixIcon: IconButton(
                      onPressed: () { setState(() { hidePassword = !hidePassword; }); },
                      icon: Icon(hidePassword ? Icons.visibility_off : Icons.visibility),
                      tooltip: hidePassword ? "Show password" : "Hide password",
                    ),
                  ),
                ),
                   
                if (isLogin) ...[
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: GestureDetector(
                      onTap: () {
                        setState(() {
                          showResetFields = !showResetFields;
                          resetLinkSent = false;
                          isSendingReset = false;
                          resetEmailController.clear();
                        });
                      },
                      child: Text(
                        showResetFields ? "Cancel Reset" : "Forgot/Reset Password?",
                        style: AppTextStyles.bodyMedium.copyWith(color: AppColors.accent),
                      ),
                    ),
                  ),
                  if (showResetFields) ...[
                    const SizedBox(height: 15),
                    TextField(
                      controller: resetEmailController,
                      enabled: !resetLinkSent,
                      decoration: InputDecoration(
                        hintText: "Enter your email",
                        suffixIcon: isSendingReset
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: Padding(
                                  padding: EdgeInsets.all(12.0),
                                  child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.accent),
                                ))
                            : resetLinkSent
                                ? const Icon(Icons.check_circle, color: AppColors.success)
                                : null,
                      ),
                    ),
                    const SizedBox(height: 15),
                    if (resetLinkSent)
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.4),
                          borderRadius: AppRadius.mdRadius,
                        ),
                        child: Text(
                          "If that email is registered, a password reset link has been sent to it.",
                          style: AppTextStyles.bodyMedium,
                        ),
                      )
                    else
                      SizedBox(
                        width: double.infinity,
                        height: 45,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.success,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: AppRadius.mdRadius),
                          ),
                          onPressed: isSendingReset ? null : sendResetLink,
                          child: const Text("SEND RESET LINK", style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ),
                  ],
                ],
                if (!isLogin) ...[
                  const SizedBox(height: 20),
                  TextField(
                    controller: confirmPasswordController,
                    obscureText: hideConfirmPassword,
                    decoration: InputDecoration(
                      hintText: "Confirm Password",
                      suffixIcon: IconButton(
                        onPressed: () { setState(() { hideConfirmPassword = !hideConfirmPassword; }); },
                        icon: Icon(hideConfirmPassword ? Icons.visibility_off : Icons.visibility),
                        tooltip: hideConfirmPassword ? "Show password" : "Hide password",
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 30),
                Container(
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, borderRadius: AppRadius.lgRadius),
                  child: Column(
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Checkbox(
                            value: acceptTerms,
                            onChanged: (v) { setState(() { acceptTerms = v!; }); },
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const SizedBox(height: 12),
                                const Text("I agree to Terms & Conditions and Privacy Policy"),
                                const SizedBox(height: 12),
                                GestureDetector(
                                  onTap: () { setState(() { showTerms = !showTerms; }); },
                                  child: Row(
                                    children: [
                                      const Text("Terms & Conditions", style: TextStyle(fontWeight: FontWeight.bold)),
                                      Icon(showTerms ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down),
                                    ],
                                  ),
                                ),
                                

if (showTerms)
  Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Container(
      constraints: const BoxConstraints(maxHeight: 300),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated, // Background color text visibility ke liye
        borderRadius: AppRadius.smRadius,
      ),
      child: SingleChildScrollView( // Isse user text ko box ke andar scroll kar sakega
        padding: const EdgeInsets.all(12),
        child: Text(
          '$kTermsAndConditionsText\n--------------------------------------------------\n$kPrivacyPolicyText',
          style: AppTextStyles.bodyRegular.copyWith(
            color: AppColors.textPrimary,
            height: 1.5,
          ),
        ),
          
),
    ),

                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 55,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: theme.colorScheme.primary, foregroundColor: theme.colorScheme.onPrimary),
                    onPressed: handleAuth,
                    child: Text(isLogin ? "LOGIN" : "SIGN UP", style: AppTextStyles.bodyLarge.copyWith(fontWeight: FontWeight.bold)),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(child: Divider(color: theme.colorScheme.outlineVariant)),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text("OR", style: AppTextStyles.bodyMedium.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                    ),
                    Expanded(child: Divider(color: theme.colorScheme.outlineVariant)),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 55,
                  child: OutlinedButton.icon(
                    onPressed: isGoogleAuthStarting ? null : handleGoogleAuth,
                    icon: isGoogleAuthStarting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const SizedBox(
                            width: 26,
                            height: 26,
                            child: CustomPaint(painter: _GoogleLogoPainter()),
                          ),
                    label: Text(
                      isGoogleAuthStarting
                          ? "CONNECTING TO GOOGLE..."
                          : (isLogin ? "CONTINUE WITH GOOGLE" : "SIGN UP WITH GOOGLE"),
                      style: AppTextStyles.bodyLarge.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                GestureDetector(
                  onTap: () { setState(() { isLogin = !isLogin; }); },
                  child: Text(isLogin ? "New user? Create account" : "Already have account? Login"),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

  
class VerifyEmailPage extends StatefulWidget {
  final String email;
  final String password;

  const VerifyEmailPage({
    super.key, 
    required this.email, 
    required this.password
  });

  @override
  State<VerifyEmailPage> createState() => _VerifyEmailPageState();
}

class _VerifyEmailPageState extends State<VerifyEmailPage> with WidgetsBindingObserver {
  bool isEmailVerified = false;
  bool canResendEmail = true;
  Timer? _timer;
  int _resendCountdown = 60;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    
    isEmailVerified = FirebaseAuth.instance.currentUser?.emailVerified ?? false;

    if (!isEmailVerified) {

      _timer = Timer.periodic(
        const Duration(seconds: 3),
        (_) => _checkEmailVerifiedStatus(),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _countdownTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkEmailVerifiedStatus();
    }
  }

  Future<void> _checkEmailVerifiedStatus() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      await user.reload();
      final refreshed = FirebaseAuth.instance.currentUser;

      if (refreshed != null && refreshed.emailVerified) {
         // Refresh the ID token so its email_verified claim is current before
         // the app starts Supabase-backed requests.
         await refreshed.getIdToken(true);
        _timer?.cancel();
        _countdownTimer?.cancel();

        if (mounted) {
          setState(() {
            isEmailVerified = true;
          });

          await ensureUserDocumentExists();

          if (mounted) {
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (_) => const MainNavigationScreen()),
            );
          }
        }
      }
    } catch (e) {
      debugPrint("Verification poll: not confirmed yet ($e)");
    }
  }

  void _startResendTimer() {
    setState(() {
      canResendEmail = false;
      _resendCountdown = 60;
    });

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_resendCountdown == 0) {
        setState(() {
          canResendEmail = true;
        });
        _countdownTimer?.cancel();
      } else {
        setState(() {
          _resendCountdown--;
        });
      }
    });
  }

  Future<void> handleResendEmail() async {
    if (!canResendEmail) return;

    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw StateError('Please sign in again to resend verification.');
      await user.sendEmailVerification();
      _startResendTimer();
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Verification link successfully sent to your inbox!"),
            behavior: SnackBarBehavior.floating,
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyErrorMessage(e, fallback: "We couldn’t send the verification email. Please wait a moment and try again.")),
            behavior: SnackBarBehavior.floating,
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: AppColors.transparent,
        automaticallyImplyLeading: false,
        actions: [
          TextButton.icon(
            onPressed: () async {
              await FcmService.signOutAndUnlink();
              resetLocalUserState();
              if (context.mounted) {
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(builder: (_) => const LoginPage()),
                );
              }
            },
            icon: const Icon(Icons.logout, size: 18, color: AppColors.error),
            label: const Text("Cancel", style: TextStyle(color: AppColors.error, fontWeight: FontWeight.bold)),
          ),
          const SizedBox(width: 10),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 10.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.mark_email_unread_outlined,
                    size: 80,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 32),

                Text(
                  "Verify your email",
                  style: AppTextStyles.displayMedium.copyWith(
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 12),

                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: RichText(
                    textAlign: TextAlign.center,
                    text: TextSpan(
                      style: AppTextStyles.bodyLarge.copyWith(
                        color: theme.colorScheme.onSurface.withOpacity(0.6),
                        height: 1.5,
                      ),
                      children: [
                        const TextSpan(text: "We have sent a secure authentication link to:\n"),
                        TextSpan(
                          text: widget.email,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 40),

                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.4),
                    borderRadius: AppRadius.lgRadius,
                    border: Border.all(
                      color: theme.colorScheme.outlineVariant.withOpacity(0.5),
                    ),
                  ),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.accent),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Text(
                          "Waiting for verification... Please click the link inside your mail application.",
                          style: AppTextStyles.labelMedium.copyWith(
                            color: theme.colorScheme.onSurface.withOpacity(0.7),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 32),

                SizedBox(
  width: double.infinity,
  height: 55,
  child: ElevatedButton(
    onPressed: canResendEmail ? handleResendEmail : null,
    style: ElevatedButton.styleFrom(
      backgroundColor: canResendEmail 
          ? theme.colorScheme.primary 
          : theme.colorScheme.surfaceContainerHighest,
      foregroundColor: canResendEmail 
          ? theme.colorScheme.onPrimary 
          : theme.colorScheme.onSurface.withOpacity(0.4),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.lgRadius),
    ),
    child: Text(
      canResendEmail 
          ? "RESEND VERIFICATION LINK" 
          : "RESEND LINK IN ${_resendCountdown}s",
      style: AppTextStyles.bodyLarge.copyWith(
        fontWeight: FontWeight.bold,
        color: canResendEmail 
            ? theme.colorScheme.onPrimary 
            : AppColors.textTertiary,
      ),
    ),
  ),
),
                const SizedBox(height: 20),
                
                TextButton(
                  onPressed: () async {
                    _timer?.cancel();
                    _countdownTimer?.cancel();
                    await FcmService.signOutAndUnlink();
                    resetLocalUserState();
                    if (mounted) {
                      Navigator.pushReplacement(
                        context,
                        MaterialPageRoute(builder: (_) => const LoginPage()),
                      );
                    }
                  },
                  child: Text(
                    "Back to Login Screen",
                    style: TextStyle(
                      color: theme.colorScheme.onSurface.withOpacity(0.6),
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GoogleLogoPainter extends CustomPainter {
  const _GoogleLogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final inset = size.width * .08;
    final rect = Rect.fromLTWH(inset, inset, size.width - inset * 2, size.height - inset * 2);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * .19
      ..strokeCap = StrokeCap.butt
      ..isAntiAlias = true;

    // Google G mark: four clean colour segments and the blue crossbar.
    stroke.color = const Color(0xFFEA4335);
    canvas.drawArc(rect, -2.35, 1.18, false, stroke);
    stroke.color = const Color(0xFFFBBC05);
    canvas.drawArc(rect, 2.45, 1.55, false, stroke);
    stroke.color = const Color(0xFF34A853);
    canvas.drawArc(rect, 1.00, 1.45, false, stroke);
    stroke.color = const Color(0xFF4285F4);
    canvas.drawArc(rect, -0.18, 1.05, false, stroke);

    final blue = Paint()
      ..color = const Color(0xFF4285F4)
      ..strokeWidth = size.width * .19
      ..strokeCap = StrokeCap.butt
      ..isAntiAlias = true;
    canvas.drawLine(Offset(size.width * .52, size.height * .51),
        Offset(size.width * .94, size.height * .51), blue);
  }

  @override
  bool shouldRepaint(covariant _GoogleLogoPainter oldDelegate) => false;
}
