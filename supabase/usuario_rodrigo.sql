-- ===========================================================================
-- SERGES — cria o acesso do Rodrigo Kunz
-- ===========================================================================
-- Cole este arquivo INTEIRO no SQL Editor do Supabase e clique em Run.
-- É idempotente: se o usuário já existir, apenas acerta a senha, confirma o
-- e-mail e garante o perfil (não duplica nada).
--
--   E-mail .... rodrigo.kunz@serges.org
--   Senha ..... Rodrigo@2026
--   Papel ..... equipe        (troque para 'gestor' na linha v_papel abaixo)
--   Setor ..... assistencial  (troque para 'financeiro' na linha v_setor)
--
-- No fim, a última coluna do resultado deve dizer "LOGIN OK".
-- Pré-requisito: admin_usuarios.sql já rodado (é de lá que vem o padrão).
-- ===========================================================================

create extension if not exists pgcrypto;

do $seed$
declare
  v_id    uuid := gen_random_uuid();
  v_email text := 'rodrigo.kunz@serges.org';
  v_senha text := 'Rodrigo@2026';
  v_nome  text := 'Rodrigo Kunz';
  v_papel text := 'equipe';         -- 'gestor' se ele precisar aprovar o SLA
  v_setor text := 'assistencial';   -- 'financeiro' para o calendário do Vinícius
  tem_provider_id boolean;
  tem_setor       boolean;
  existente uuid;
begin
  select id into existente from auth.users where lower(email) = v_email;

  -- A coluna setor só existe depois do setores.sql. Sem ela, o perfil é
  -- gravado sem setor (o app trata como assistencial, que é o padrão).
  select exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'profiles' and column_name = 'setor'
  ) into tem_setor;

  if existente is not null then
    -- Já existe: só garante senha, e-mail confirmado e perfil.
    update auth.users
       set encrypted_password = extensions.crypt(v_senha, extensions.gen_salt('bf')),
           email_confirmed_at = coalesce(email_confirmed_at, now()),
           updated_at = now()
     where id = existente;
    v_id := existente;
    raise notice 'Usuário já existia — senha e perfil atualizados (%).', v_email;
  else
    insert into auth.users (
      instance_id, id, aud, role, email, encrypted_password,
      email_confirmed_at, created_at, updated_at,
      raw_app_meta_data, raw_user_meta_data,
      confirmation_token, recovery_token, email_change_token_new, email_change
    ) values (
      '00000000-0000-0000-0000-000000000000', v_id, 'authenticated', 'authenticated',
      v_email, extensions.crypt(v_senha, extensions.gen_salt('bf')),
      now(), now(), now(),
      '{"provider":"email","providers":["email"]}'::jsonb,
      jsonb_build_object('name', v_nome),
      '', '', '', ''   -- tokens vazios: nulos quebram o login do GoTrue
    );

    -- A coluna provider_id entrou em versões mais novas do GoTrue.
    select exists (
      select 1 from information_schema.columns
      where table_schema = 'auth' and table_name = 'identities' and column_name = 'provider_id'
    ) into tem_provider_id;

    if tem_provider_id then
      execute $i$
        insert into auth.identities (id, user_id, identity_data, provider, provider_id,
                                     last_sign_in_at, created_at, updated_at)
        values (gen_random_uuid(), $1, $2, 'email', $3, now(), now(), now())
      $i$ using v_id, jsonb_build_object('sub', v_id::text, 'email', v_email), v_id::text;
    else
      execute $i$
        insert into auth.identities (id, user_id, identity_data, provider,
                                     last_sign_in_at, created_at, updated_at)
        values (gen_random_uuid(), $1, $2, 'email', now(), now(), now())
      $i$ using v_id, jsonb_build_object('sub', v_id::text, 'email', v_email);
    end if;

    raise notice 'Usuário criado: % (papel %).', v_email, v_papel;
  end if;

  -- Perfil (vale para os dois caminhos acima).
  if tem_setor then
    execute $p$
      insert into public.profiles (id, email, nome, role, setor)
      values ($1, $2, $3, $4, $5)
      on conflict (id) do update
        set email = excluded.email, nome = excluded.nome,
            role = excluded.role, setor = excluded.setor
    $p$ using v_id, v_email, v_nome, v_papel, v_setor;
  else
    insert into public.profiles (id, email, nome, role)
    values (v_id, v_email, v_nome, v_papel)
    on conflict (id) do update
      set email = excluded.email, nome = excluded.nome, role = excluded.role;
  end if;
end;
$seed$;

-- ---------------------------------------------------------------------------
-- VERIFICAÇÃO — confere as pré-condições reais do login.
-- Se a última coluna disser "LOGIN OK", pode entrar no app com a senha acima.
-- ---------------------------------------------------------------------------
select
  u.email,
  p.nome,
  p.role                                             as papel,
  (u.encrypted_password = extensions.crypt('Rodrigo@2026', u.encrypted_password))
                                                     as senha_confere,
  (u.email_confirmed_at is not null)                 as email_confirmado,
  (i.id is not null)                                 as identidade_ok,
  case
    when u.encrypted_password is distinct from extensions.crypt('Rodrigo@2026', u.encrypted_password)
      then 'FALHA: senha não confere'
    when u.email_confirmed_at is null then 'FALHA: e-mail não confirmado'
    when i.id is null then 'FALHA: falta a identidade de e-mail'
    when u.confirmation_token is null or u.recovery_token is null
      or u.email_change_token_new is null or u.email_change is null
      then 'FALHA: tokens nulos quebram o login do GoTrue'
    when p.id is null then 'FALHA: perfil não criado em public.profiles'
    else 'LOGIN OK'
  end                                                as veredito
from auth.users u
left join public.profiles p on p.id = u.id
left join auth.identities i on i.user_id = u.id and i.provider = 'email'
where lower(u.email) = 'rodrigo.kunz@serges.org';
