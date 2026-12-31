import 'dart:math';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../theme/gost_theme.dart';
import '../../security/gost_runtime.dart';
import '../../security/duress/duress_vault_service.dart';
import '../../security/duress/duress_profile_storage_context.dart';
import '../../security/duress/safety_recovery_backup.dart';
import '../../security/duress/safety_recovery_backup_service.dart';
import '../../security/duress/safety_recovery_restore_screen.dart';
import '../../security/duress/duress_vault_setup_screen.dart';
import '../chat/presentation/chat_list_screen.dart';

class AuthGate extends StatelessWidget {
  const AuthGate({
    super.key,
    required this.requireLocalUnlock,
    required this.onLocalLock,
    required this.onLocalVaultCreated,
    required this.onEraseLocalData,
  });

  final bool requireLocalUnlock;
  final VoidCallback onLocalLock;
  final VoidCallback onLocalVaultCreated;
  final Future<void> Function(String pin) onEraseLocalData;

  @override
  Widget build(BuildContext context) {
    final client = Supabase.instance.client;
    return StreamBuilder<AuthState>(
      stream: client.auth.onAuthStateChange,
      builder: (context, snapshot) {
        final session = snapshot.data?.session ?? client.auth.currentSession;
        if (session == null) {
          if (requireLocalUnlock) {
            WidgetsBinding.instance.addPostFrameCallback((_) => onLocalLock());
            return const Scaffold(body: Center(child: CircularProgressIndicator()));
          }
          return const AuthScreen();
        }
        return _SignedInBootstrap(
          userId: session.user.id,
          onLocalVaultCreated: onLocalVaultCreated,
          onLocalLock: onLocalLock,
          onEraseLocalData: onEraseLocalData,
        );
      },
    );
  }
}

class _SignedInBootstrap extends StatefulWidget {
  const _SignedInBootstrap({
    required this.userId,
    required this.onLocalVaultCreated,
    required this.onLocalLock,
    required this.onEraseLocalData,
  });
  final String userId;
  final VoidCallback onLocalVaultCreated;
  final VoidCallback onLocalLock;
  final Future<void> Function(String pin) onEraseLocalData;
  @override
  State<_SignedInBootstrap> createState() => _SignedInBootstrapState();
}

class _SignedInBootstrapState extends State<_SignedInBootstrap> {
  bool _checkingVault = true;
  bool _needsRestoreChoice = false;
  String? _publicId;
  String? _bootstrapError;
  late Future<void> _activation;

  Future<void> _activateRealProfile() async {
    await GostRuntime.instance.initialize(
      storage: DuressProfileStorageContext.instance.storage,
    );
    if (!mounted) {
      GostRuntime.instance.deactivate();
      return;
    }
    await GostRuntime.instance.activate(widget.userId);
  }

  Future<void> _prepare() async {
    try {
      final state = await DuressVaultService.instance.inspect();
      if (state == DuressVaultState.empty) {
        final response = await Supabase.instance.client.functions.invoke(
          'gost-accounts',
          body: const <String, String>{'action': 'me'},
        );
        if (response.status < 200 || response.status >= 300) {
          throw StateError('Kontots Gost-ID kunde inte hämtas.');
        }
        final data = Map<String, dynamic>.from(response.data as Map);
        final id = data['public_id'];
        if (id is! String || id.isEmpty) {
          throw StateError('Kontot saknar ett giltigt Gost-ID.');
        }
        if (mounted) {
          setState(() {
            _publicId = id;
            _checkingVault = false;
          });
        }
        return;
      }
      if (state == DuressVaultState.interrupted) {
        throw StateError('En ofärdig lokal konfiguration finns. Gå tillbaka till låsskärmen.');
      }
      final restorePending = await DuressProfileStorageContext.instance.storage
          .read(key: 'gost.recovery.restore_pending');
      if (restorePending == 'true') {
        if (mounted) {
          setState(() {
            _needsRestoreChoice = true;
            _checkingVault = false;
          });
        }
        return;
      }
      _activation = _activateRealProfile();
      await _activation;
      if (mounted) setState(() => _checkingVault = false);
    } catch (error, stackTrace) {
      // Keep the user-facing message generic, but preserve the underlying
      // failure in Android/GitHub test logs so startup faults can be diagnosed.
      debugPrint('Gost startup bootstrap failed: $error\n$stackTrace');
      if (mounted) {
        setState(() {
          _bootstrapError = 'Gost kunde inte starta säkert. Inga lokala valvfiler har raderats.';
          _checkingVault = false;
        });
      }
    }
  }

  Future<void> _createLocalVault(String primaryPin, String decoyPin) async {
    final id = _publicId;
    if (id == null) throw StateError('Gost-ID saknas.');
    final response = await Supabase.instance.client.functions.invoke(
      'gost-accounts',
      body: <String, String>{
        'action': 'login',
        'public_id': id,
        'pin': primaryPin,
      },
    );
    if (response.status < 200 || response.status >= 300) {
      throw StateError('Primär PIN kunde inte verifieras mot kontot.');
    }
    final data = Map<String, dynamic>.from(response.data as Map);
    final tokenHash = data['token_hash'];
    if (tokenHash is! String || tokenHash.isEmpty) {
      throw StateError('Kontoinloggningen kunde inte slutföras.');
    }
    await Supabase.instance.client.auth.verifyOTP(
      tokenHash: tokenHash,
      type: OtpType.magiclink,
    );
    await DuressVaultService.instance.create(
      primaryPin: primaryPin,
      decoyPin: decoyPin,
      publicId: id,
    );
    final opened = await DuressVaultService.instance.unlock(primaryPin);
    if (opened.status != DuressUnlockStatus.opened ||
        opened.blobKey == null ||
        opened.storageBlobName == null) {
      opened.dispose();
      throw StateError('The newly created local profile could not be opened.');
    }
    DuressProfileStorageContext.instance.activate(
      blobKey: opened.blobKey!,
      storageBlobName: opened.storageBlobName!,
    );
    opened.dispose();
    await DuressProfileStorageContext.instance.storage.write(
      key: 'gost.recovery.restore_pending',
      value: 'true',
    );
    widget.onLocalVaultCreated();
    if (!mounted) return;
    setState(() {
      _checkingVault = false;
      _needsRestoreChoice = true;
      _publicId = null;
      _bootstrapError = null;
    });
  }

  @override
  void initState() {
    super.initState();
    _activation = Future<void>.value();
    _prepare();
  }

  @override
  void didUpdateWidget(covariant _SignedInBootstrap old) {
    super.didUpdateWidget(old);
    if (old.userId != widget.userId) {
      _checkingVault = true;
      _publicId = null;
      _bootstrapError = null;
      _prepare();
    }
  }

  Future<void> _restoreProfile(String rawKey) async {
    final key = SafetyRecoveryKey.decode(rawKey);
    try {
      await SafetyRecoveryBackupService.instance.restoreToActiveProfile(
        recoveryKey: key,
      );
    } finally {
      key.fillRange(0, key.length, 0);
    }
    await _finishLocalProfileActivation();
  }

  Future<void> _startFreshProfile() async {
    await DuressProfileStorageContext.instance.storage.write(
      key: 'gost.recovery.restore_decided',
      value: 'true',
    );
    await DuressProfileStorageContext.instance.storage.delete(
      key: 'gost.recovery.restore_pending',
    );
    await _finishLocalProfileActivation();
  }

  Future<void> _finishLocalProfileActivation() async {
    if (!mounted) return;
    setState(() {
      _checkingVault = true;
      _needsRestoreChoice = false;
      _bootstrapError = null;
    });
    try {
      _activation = _activateRealProfile();
      await _activation;
      if (mounted) setState(() => _checkingVault = false);
    } catch (error, stackTrace) {
      debugPrint('Gost restored-profile activation failed: $error\n$stackTrace');
      if (mounted) {
        setState(() {
          _checkingVault = false;
          _bootstrapError = 'Gost kunde inte aktivera den återställda profilen. Lås upp igen och försök.';
        });
      }
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checkingVault) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_bootstrapError != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Gost kunde inte starta')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_bootstrapError!, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => setState(() {
                    _checkingVault = true;
                    _bootstrapError = null;
                    _prepare();
                  }),
                  child: const Text('Försök igen'),
                ),
                TextButton(
                  onPressed: () => Supabase.instance.client.auth.signOut(),
                  child: const Text('Logga ut'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (_needsRestoreChoice) {
      return SafetyRecoveryRestoreScreen(
        onRestore: _restoreProfile,
        onStartFresh: _startFreshProfile,
      );
    }
    if (_publicId != null) {
      return DuressVaultSetupScreen(
        publicId: _publicId!,
        onCreate: _createLocalVault,
      );
    }
    return FutureBuilder<void>(
      future: _activation,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        if (snapshot.hasError) {
          return Scaffold(
            appBar: AppBar(title: const Text('Gost kunde inte starta')),
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Gost kunde inte starta den riktiga profilen.'),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => setState(() {
                        _activation = _activateRealProfile();
                      }),
                      child: const Text('Försök igen'),
                    ),
                    TextButton(
                      onPressed: () => Supabase.instance.client.auth.signOut(),
                      child: const Text('Logga ut'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        return ChatListScreen(
          userId: widget.userId,
          onLocalLock: widget.onLocalLock,
          onEraseLocalData: widget.onEraseLocalData,
        );
      },
    );
  }
}

enum _AuthMode { login, register, recover }
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});
  @override State<AuthScreen> createState() => _AuthScreenState();
}
class _AuthScreenState extends State<AuthScreen>{
  final _id=TextEditingController(),_pin=TextEditingController(),_recovery=TextEditingController();
  _AuthMode _mode=_AuthMode.login;
  bool _busy=false;
  String? _error,_publicId,_recoveryKey,_pendingToken;
  @override void dispose(){_id.dispose();_pin.dispose();_recovery.dispose();super.dispose();}

  String _newRecoveryKey()=>List<int>.generate(32,(_)=>Random.secure().nextInt(256)).map((v)=>v.toRadixString(16).padLeft(2,'0')).join();

  Future<void> _submit() async{
    setState(() {_busy=true;_error=null;_publicId=null;_recoveryKey=null;_pendingToken=null;});
    try{
      final client=Supabase.instance.client;
      final recovery=_mode==_AuthMode.register?_newRecoveryKey():_pin.text.trim();
      final response=await client.functions.invoke('gost-accounts',body:{
        'action':_mode==_AuthMode.register?'register':_mode==_AuthMode.recover?'recover':'login',
        if(_mode!=_AuthMode.register)'public_id':_id.text.trim(),
        if(_mode==_AuthMode.login)'pin':_pin.text.trim(),
        if(_mode==_AuthMode.recover)'recovery_key':_recovery.text.trim(),
        if(_mode==_AuthMode.recover)'new_pin':_pin.text.trim(),
        if(_mode==_AuthMode.register)'pin':_pin.text.trim(),
        if(_mode==_AuthMode.register)'recovery_key':recovery,
      });
      if(response.status<200||response.status>=300)throw Exception('Kontot kunde inte verifieras.');
      final data=Map<String,dynamic>.from(response.data as Map);
      final token=data['token_hash'] as String?;
      if(token==null)throw Exception('Servern returnerade ingen inloggningssession.');
      if(_mode==_AuthMode.register&&mounted){
        setState(() {_publicId=data['public_id'] as String?;_recoveryKey=data['recovery_key'] as String?;_pendingToken=token;});
      }else{
        await client.auth.verifyOTP(tokenHash:token,type:OtpType.magiclink);
      }
    }catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Widget _modeButton(String label,_AuthMode mode)=>TextButton(
    onPressed:_busy?null:()=>setState(() {_mode=mode;_error=null;_publicId=null;_recoveryKey=null;_pendingToken=null;}),
    child:Text(label,style:TextStyle(color:_mode==mode?GostTheme.accent:null)));

  @override Widget build(BuildContext context){
    final registering=_mode==_AuthMode.register;
    final recovering=_mode==_AuthMode.recover;
    return Scaffold(body:SafeArea(child:Center(child:SingleChildScrollView(padding:const EdgeInsets.all(24),child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:420),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const Icon(Icons.shield_moon_outlined,color:GostTheme.accent,size:56),
      const SizedBox(height:18),
      const Text('Gost',textAlign:TextAlign.center,style:TextStyle(fontSize:34,fontWeight:FontWeight.w800)),
      const SizedBox(height:8),
      Text(registering?'Skapa ditt anonyma konto':recovering?'Återställ konto':'Logga in med Gost-ID',textAlign:TextAlign.center,style:const TextStyle(color:GostTheme.muted)),
      const SizedBox(height:28),
      if(!registering)TextField(controller:_id,autocorrect:false,textCapitalization:TextCapitalization.characters,decoration:const InputDecoration(labelText:'Ditt Gost-ID',hintText:'GOST-XXXXXXXXXX')),
      if(!registering)const SizedBox(height:12),
      TextField(controller:_pin,obscureText:true,keyboardType:TextInputType.number,decoration:InputDecoration(labelText:recovering?'Välj ny PIN (6–10 siffror)':registering?'Välj PIN (6–10 siffror)':'Login-PIN')),
      if(recovering)...[
        const SizedBox(height:12),
        TextField(controller:_recovery,obscureText:true,keyboardType:TextInputType.visiblePassword,decoration:const InputDecoration(labelText:'Återställningsnyckel (64 tecken)')),
      ],
      if(_error!=null)...[const SizedBox(height:12),Text(_error!,style:const TextStyle(color:Colors.redAccent))],
      const SizedBox(height:20),
      FilledButton(onPressed:_busy?null:_submit,child:Text(_busy?'Arbetar…':registering?'Skapa konto':recovering?'Återställ PIN och logga in':'Logga in')),
      if(!registering)...[
        _modeButton('Skapa nytt konto',_AuthMode.register),
        _modeButton('Jag har tappat min PIN – återställ med nyckel',_AuthMode.recover),
      ]else _modeButton('Tillbaka till inloggning',_AuthMode.login),
      if(_publicId!=null&&_recoveryKey!=null)...[
        const Divider(height:32),
        const Text('Spara dessa uppgifter nu',style:TextStyle(fontWeight:FontWeight.bold,color:GostTheme.accent)),
        const Text('Återställningsnyckeln visas bara här. Om du tappar den kan kontot inte återställas på en ny telefon.'),
        const SizedBox(height:12),
        SelectableText('Gost-ID: $_publicId\nÅterställningsnyckel: $_recoveryKey',style:const TextStyle(fontFamily:'monospace')),
        const SizedBox(height:12),
        FilledButton(onPressed:_busy?null:()async{setState(() {_busy=true;});try{await Supabase.instance.client.auth.verifyOTP(tokenHash:_pendingToken!,type:OtpType.magiclink);}catch(e){if(mounted)setState(() {_error=e.toString();});}finally{if(mounted)setState(() {_busy=false;});}},child:const Text('Jag har sparat nyckeln – fortsätt')),
      ],
    ]))))));
  }
}
