

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models.dart';
import '../auth_screen.dart';
import '../fcm_service.dart';
import '../theme/theme.dart';
import '../posts/hidden_posts_list_screen.dart';
import '../social/blocked_users_list_screen.dart';
import '../utils/friendly_error.dart';

    class SecurityPage extends StatefulWidget {
  const SecurityPage({super.key});

  @override
  State<SecurityPage> createState() => _SecurityPageState();
}
class _SecurityPageState extends State<SecurityPage> {
  final TextEditingController currentPasswordController = TextEditingController();
  final TextEditingController newPasswordController = TextEditingController();
  final TextEditingController emailController = TextEditingController();

  bool hideCurrentPassword = true;
  bool hideNewPassword = true;
  bool passwordMatched = false;
  bool isLoading = false;
  Stream<List<Map<String, dynamic>>>? _blockedUsersStream;
  Stream<List<Map<String, dynamic>>>? _hiddenPostsStream;

  @override
  void initState() {
    super.initState();
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser != null) {
      _blockedUsersStream = Supabase.instance.client
          .from(kUsersCollection)
          .stream(primaryKey: ['uid'])
          .eq('uid', currentUser.uid);
      _hiddenPostsStream = Supabase.instance.client
          .from(kUsersCollection)
          .stream(primaryKey: ['uid'])
          .eq('uid', currentUser.uid);
    }
    final currentUserEmail = currentUser?.email;
    if (currentUserEmail != null) {
      emailController.text = currentUserEmail;
    }
  }

  Future<void> verifyCurrentPassword() async {
    final user = FirebaseAuth.instance.currentUser;
    final password = currentPasswordController.text.trim();

    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Your session has expired. Please sign in again.")),
      );
      return;
    }

    final hasPasswordProvider = user.providerData.any((provider) => provider.providerId == 'password');
    if (!hasPasswordProvider) {
      if (!mounted) return;
      setState(() => passwordMatched = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("No password is set for this sign-in method. You can create one now."), backgroundColor: AppColors.info),
      );
      return;
    }

    if (password.isEmpty || user.email == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Enter your current account password.")),
      );
      return;
    }

    setState(() {
      isLoading = true;
    });

    try {
      final credential = EmailAuthProvider.credential(email: user.email!, password: password);
      await user.reauthenticateWithCredential(credential);

      if (!mounted) return;
      setState(() {
        passwordMatched = true;
        isLoading = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Password successfully verified!"), backgroundColor: AppColors.success),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("The current password is incorrect. Please try again."), backgroundColor: AppColors.error),
      );
    }
  }

  Future<void> saveNewPassword() async {
    final user = FirebaseAuth.instance.currentUser;
    final newPassword = newPasswordController.text.trim();

    if (user == null) return;

    if (newPassword.isEmpty || newPassword.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("The new password must be at least 8 characters long.")),
      );
      return;
    }

    setState(() {
      isLoading = true;
    });

    try {
      final hasPasswordProvider = user.providerData.any((provider) => provider.providerId == 'password');
      if (hasPasswordProvider) {
        await user.updatePassword(newPassword);
      } else {
        // Google-created accounts do not have a password provider yet.
        // Link an email/password credential instead of updating a non-existent password.
        final email = user.email;
        if (email == null || email.isEmpty) {
          throw StateError('This account does not have an email address for password setup.');
        }
        final credential = EmailAuthProvider.credential(email: email, password: newPassword);
        await user.linkWithCredential(credential);
      }

      if (!mounted) return;
      setState(() {
        passwordMatched = false;
        isLoading = false;
        currentPasswordController.clear();
        newPasswordController.clear();
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Password successfully updated!"), backgroundColor: AppColors.success),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyErrorMessage(e, fallback: "We couldn’t update your password. Check your connection and try again.")), backgroundColor: AppColors.error),
      );
    }
  }

  Future<void> sendPasswordResetEmail() async {
    final email = emailController.text.trim();

    if (email.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Enter the email address linked to your account.")),
      );
      return;
    }

    setState(() {
      isLoading = true;
    });

    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);

      if (!mounted) return;
      setState(() {
        isLoading = false;
      });

      showDialog(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text("Reset Link Sent"),
          content: const Text("If an account exists for this email, reset instructions will be sent. Please check your inbox."),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("OK"),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyErrorMessage(e, fallback: "We couldn’t send password reset instructions. Check your connection and try again.")), backgroundColor: AppColors.error),
      );
    }
  }

  Future<void> deleteAccountFlow() async {
    if (!passwordMatched) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Please verify your current password first.")),
      );
      return;
    }

    final confirmController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text("Delete Account"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "This permanently deletes your account, posts, comments, and associated account data. This cannot be undone.",
            ),
            const SizedBox(height: 12),
            const Text("Type DELETE to confirm:"),
            const SizedBox(height: 8),
            TextField(
              controller: confirmController,
              decoration: const InputDecoration(border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, confirmController.text.trim() == "DELETE"),
            child: const Text("Delete", style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() { isLoading = true; });

    try {
      // The profile deletion also removes the stored FCM token. Treat unlinking
      // this device as best-effort so a token update failure cannot block deletion.
      try {
        await FcmService.unlinkCurrentUserToken();
      } catch (error) {
        debugPrint('FCM token unlink skipped during account deletion: $error');
      }
      final currentUser = FirebaseAuth.instance.currentUser;
      if (currentUser == null) {
        throw StateError('Your session has expired. Please sign in again.');
      }
      final firebaseIdToken = await currentUser.getIdToken(true);
      if (firebaseIdToken == null || firebaseIdToken.isEmpty) {
        throw StateError('Could not verify your Firebase session. Please sign in again.');
      }
      await Supabase.instance.client.functions.invoke(
        'delete-account',
        headers: {'Authorization': 'Bearer $firebaseIdToken'},
      );
      try {
        await GoogleSignIn().signOut();
      } catch (error) {
        debugPrint('Google session cleanup skipped after account deletion: $error');
      }
      await FirebaseAuth.instance.signOut();
      resetLocalUserState();

      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const LoginPage()),
          (route) => false,
        );
      }
    } catch (e) {
      setState(() { isLoading = false; });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyErrorMessage(e, fallback: "We couldn’t delete your account. Please try again or contact support if the problem continues.")), backgroundColor: AppColors.error),
        );
      }
    }
  }

  Future<void> handleLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text("Log Out?"),
        content: const Text("Are you sure you want to log out of your ProSN account?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text("Log Out", style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    try {
      await FcmService.signOutAndUnlink();
      resetLocalUserState();
      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(
            builder: (context) => const LoginPage(), // Apne login screen widget ka naam match karein
          ),
          (Route<dynamic> route) => false,
        );

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Successfully Logged Out"), 
            backgroundColor: AppColors.info
          ),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyErrorMessage(e, fallback: "We couldn’t log you out. Please try again.")), 
          backgroundColor: AppColors.error
        ),
      );
    }
  }

  @override
  void dispose() {
    currentPasswordController.dispose();
    newPasswordController.dispose();
    emailController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currentUser = FirebaseAuth.instance.currentUser;

    if (currentUser == null) {
      return const Scaffold(
        body: Center(child: Text("Please Login first")),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text("Security Settings"),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout, color: AppColors.error),
            tooltip: 'Logout Account',
            onPressed: handleLogout,
          ),
        ],
      ),
      body: SafeArea(
        child: Stack(
          children: [
            ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 80),
              children: [
              StreamBuilder<List<Map<String, dynamic>>>(
                stream: _blockedUsersStream,
                builder: (context, snapshot) {
                  int blockedCount = 0;
                  if (snapshot.hasData && snapshot.data!.isNotEmpty) {
                    var userData = snapshot.data!.first;
                    List<dynamic> blockedList = userData['blockedUsers'] ?? [];
                    blockedCount = blockedList.length;
                  }

                  return Card(
                    margin: const EdgeInsets.only(bottom: 20),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: AppRadius.lgRadius,
                      side: BorderSide(color: theme.colorScheme.outlineVariant.withOpacity(0.5)),
                    ),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      leading: const Icon(Icons.block, color: AppColors.error, size: 28),
                      title: const Text("Blocked Users", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                      subtitle: const Text("Manage your blocked accounts"),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.errorContainer.withOpacity(0.5),
                              borderRadius: AppRadius.mdRadius,
                            ),
                            child: Text(
                              "$blockedCount",
                              style: TextStyle(fontWeight: FontWeight.bold, color: theme.colorScheme.error),
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Icon(Icons.arrow_forward_ios, size: 16),
                        ],
                      ),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const BlockedUsersListScreen()),
                        );
                      },
                    ),
                  );
                },
              ),

              const Divider(),
              const SizedBox(height: 15),
                
StreamBuilder<List<Map<String, dynamic>>>(
  stream: _hiddenPostsStream,
  builder: (context, snapshot) {
    int hiddenCount = 0;
    if (snapshot.hasData && snapshot.data!.isNotEmpty) {
      var userData = snapshot.data!.first;
      List<dynamic> hiddenList = userData['hiddenPosts'] ?? [];
      hiddenCount = hiddenList.length;
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 20),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.lgRadius,
        side: BorderSide(color: theme.colorScheme.outlineVariant.withOpacity(0.5)),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: const Icon(Icons.visibility_off, color: AppColors.warning, size: 28),
        title: const Text("Hidden Posts", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        subtitle: const Text("View and unhide your hidden posts."),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.warning.withOpacity(0.2),
                borderRadius: AppRadius.mdRadius,
              ),
              child: Text(
                "$hiddenCount",
                style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.warning),
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.arrow_forward_ios, size: 16),
          ],
        ),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const HiddenPostsListScreen()),
          );
        },
      ),
    );
  },
),

              const Text("Change Password", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 20),
              
              TextField(
                controller: currentPasswordController,
                obscureText: hideCurrentPassword,
                enabled: !passwordMatched,
                decoration: InputDecoration(
                  hintText: "Current Password",
                  filled: true,
                  fillColor: theme.colorScheme.surfaceContainerHighest,
                  border: OutlineInputBorder(borderRadius: AppRadius.lgRadius, borderSide: BorderSide.none),
                  suffixIcon: IconButton(
                    onPressed: () {
                      setState(() {
                        hideCurrentPassword = !hideCurrentPassword;
                      });
                    },
                    tooltip: hideCurrentPassword ? "Show password" : "Hide password",
                    icon: Icon(hideCurrentPassword ? Icons.visibility_off : Icons.visibility),
                  ),
                ),
              ),
              const SizedBox(height: 15),
              
              if (!passwordMatched)
                SizedBox(
                  height: 50,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: theme.colorScheme.primary, 
                      foregroundColor: theme.colorScheme.onPrimary,
                      shape: RoundedRectangleBorder(borderRadius: AppRadius.mdRadius),
                    ),
                    onPressed: verifyCurrentPassword,
                    child: const Text("VERIFY CURRENT PASSWORD"),
                  ),
                ),

              if (passwordMatched) ...[
                const SizedBox(height: 20),
                TextField(
                  controller: newPasswordController,
                  obscureText: hideNewPassword,
                  decoration: InputDecoration(
                    hintText: "New Password",
                    filled: true,
                    fillColor: theme.colorScheme.surfaceContainerHighest,
                    border: OutlineInputBorder(borderRadius: AppRadius.lgRadius, borderSide: BorderSide.none),
                    suffixIcon: IconButton(
                      onPressed: () {
                        setState(() {
                          hideNewPassword = !hideNewPassword;
                        });
                      },
                      tooltip: hideNewPassword ? "Show password" : "Hide password",
                      icon: Icon(hideNewPassword ? Icons.visibility_off : Icons.visibility),
                    ),
                  ),
                ),
                const SizedBox(height: 15),
                SizedBox(
                  height: 50,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.success, 
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: AppRadius.mdRadius),
                    ),
                    onPressed: saveNewPassword,
                    child: const Text("SAVE NEW PASSWORD"),
                  ),
                ),
              ],

              const Padding(
                padding: EdgeInsets.symmetric(vertical: 25),
                child: Divider(),
              ),

              const Text("Forgot Password?", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              const Text(
                "Send password reset link",
                style: TextStyle(fontSize: 13, color: AppColors.textTertiary),
              ),
              const SizedBox(height: 15),
              
              TextField(
                controller: emailController,
                readOnly: true,
                style: const TextStyle(color: AppColors.textTertiary, fontWeight: FontWeight.bold),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: theme.colorScheme.surfaceContainerHighest.withOpacity(0.5),
                  border: OutlineInputBorder(borderRadius: AppRadius.lgRadius, borderSide: BorderSide.none),
                  prefixIcon: const Icon(Icons.verified_user_outlined, color: AppColors.success),
                ),
              ),
              const SizedBox(height: 15),
              SizedBox(
                height: 50,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: theme.colorScheme.primary,
                    side: BorderSide(color: theme.colorScheme.primary),
                    shape: RoundedRectangleBorder(borderRadius: AppRadius.mdRadius),
                  ),
                  onPressed: sendPasswordResetEmail,
                  child: const Text("SEND RESET LINK EMAIL"),
                ),
              ),
              const SizedBox(height: 32),
              const Divider(color: AppColors.error),
              const SizedBox(height: 12),
              const Text(
                "Danger Zone",
                style: TextStyle(color: AppColors.error, fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 4),
              const Text(
                "Permanently delete your account, posts, comments, and associated account data. This cannot be undone.",
                style: TextStyle(color: AppColors.textTertiary, fontSize: 13),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 50,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.error,
                    side: const BorderSide(color: AppColors.error),
                    shape: RoundedRectangleBorder(borderRadius: AppRadius.mdRadius),
                  ),
                  onPressed: deleteAccountFlow,
                  child: const Text("DELETE ACCOUNT"),
                ),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () async {
                  final uri = Uri.parse(
                    'https://policies.prosn.in/policy/account-deletion.html',
                  );
                  final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
                  if (!opened && mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Could not open the account-deletion page.')),
                    );
                  }
                },
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('Delete account from the website'),
              ),
            ],
          ),
          
          if (isLoading)
            Container(
              color: Colors.black26,
              child: const Center(child: CircularProgressIndicator()),
            )
        ],
      ),
      ),
    );
  }
}
