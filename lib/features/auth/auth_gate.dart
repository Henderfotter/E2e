import 'dart:math';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../theme/gost_theme.dart';
import '../../security/gost_runtime.dart';
import '../chat/presentation/chat_list_screen.dart';

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});
  @override
  Widget build(BuildContext context) {
    final client = Supabase.instance.client;
    return StreamBuilder<AuthState>(
      stream: client.auth.onAuthStateChange,
      builder: (context, snapshot) {
        final session = snapshot.data?.session ?? client.auth.currentSession;
        if (session == null) return const AuthScreen();
        return _SignedInBootstrap(userId: session.user.id);
      },
    );
  }
}

class _SignedInBootstrap extends StatefulWidget {
  const _SignedInBootstrap({required this.userId});
  final String userId;
  @override
  State<_SignedInBootstrap> createState() => _SignedInBootstrapState();
}

class _SignedInBootstrapState extends State<_SignedInBootstrap> {
  late Future<void> _activation;

  Future<void> _activateRealProfile() async {
    await GostRuntime.instance.initialize();
    await GostRuntime.instance.activate(widget.userId);
  }

  @override
  void initState() {
    super.initState();
    _activation = _activateRealProfile();
  }

  @override
  void didUpdateWidget(covariant _SignedInBootstrap old) {
    super.didUpdateWidget(old);
    if (old.userId != widget.userId) {
      _activation = _activateRealProfile();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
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
                  Text('${snapshot.error}', textAlign: TextAlign.center),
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
      return ChatListScreen(userId: widget.userId);
    },
  );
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
