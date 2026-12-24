defmodule Spitegear.AccountsTest do
  use Spitegear.DataCase, async: true

  alias Spitegear.Accounts
  alias Spitegear.Accounts.User

  describe "verify_password/2" do
    test "accepts the password of a newly created user and rejects others" do
      {:ok, user} = Accounts.create_user("frodo", "correct horse battery")

      assert Accounts.verify_password(user, "correct horse battery")
      refute Accounts.verify_password(user, "wrong horse battery")
    end

    test "accepts a stored hash made by another bcrypt implementation" do
      # From Postgres pgcrypto: crypt('correct horse battery', gen_salt('bf', 12))
      user = %User{password_hash: "$2a$12$dqDuw7Y/bO5ydSL8YXbYSupfBvsJoJK51iY8W/RRgP446uQgkOvgS"}

      assert Accounts.verify_password(user, "correct horse battery")
      refute Accounts.verify_password(user, "wrong horse battery")
    end

    test "rejects a missing user" do
      refute Accounts.verify_password(nil, "correct horse battery")
    end
  end
end
