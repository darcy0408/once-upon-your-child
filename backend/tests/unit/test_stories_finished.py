"""The per-child record of stories read to the end."""

from datetime import datetime, timedelta, timezone

import jwt

from backend.database import db
from backend.models import StoryFinish, User
from backend.services.data_retention import purge_user_data


def _user(app, user_id):
    with app.app_context():
        if db.session.get(User, user_id) is None:
            user = User(
                id=user_id,
                username=f"user_{user_id}",
                email=f"{user_id}@example.com",
                password_hash="hashed",
            )
            db.session.add(user)
            db.session.commit()
    return user_id


def _headers(app, user_id):
    secret = app.config.get("JWT_SECRET_KEY") or "dev-secret-key"
    token = jwt.encode(
        {
            "user_id": user_id,
            "sub": user_id,
            "type": "access",
            "exp": int((datetime.now(timezone.utc) + timedelta(hours=1)).timestamp()),
        },
        secret,
        algorithm="HS256",
    )
    return {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}


def _post(client, user_id, headers, keys, child=None):
    body = {"story_keys": keys}
    if child is not None:
        body["child_profile_id"] = child
    return client.post(f"/users/{user_id}/stories-finished", json=body, headers=headers)


def test_a_story_read_twice_counts_once(client):
    uid = _user(client.application, "finish-user-1")
    headers = _headers(client.application, uid)

    assert _post(client, uid, headers, ["story-a"]).status_code == 200
    again = _post(client, uid, headers, ["story-a", "story-a", "story-b"])

    assert again.status_code == 200
    assert again.get_json()["stories_finished_count"] == 2
    assert again.get_json()["story_keys"] == ["story-a", "story-b"]


def test_each_child_has_their_own_count(client):
    uid = _user(client.application, "finish-user-2")
    headers = _headers(client.application, uid)

    _post(client, uid, headers, ["s1", "s2", "s3"], child="child-a")
    _post(client, uid, headers, ["s1"], child="child-b")

    def count(child):
        url = f"/users/{uid}/stories-finished"
        if child:
            url += f"?child_profile_id={child}"
        return client.get(url, headers=headers).get_json()["stories_finished_count"]

    assert count("child-a") == 3
    assert count("child-b") == 1
    assert count(None) == 0


def test_another_account_cannot_read_or_write(client):
    owner = _user(client.application, "finish-owner")
    other = _user(client.application, "finish-other")
    _post(client, owner, _headers(client.application, owner), ["s1"])
    other_headers = _headers(client.application, other)

    read = client.get(f"/users/{owner}/stories-finished", headers=other_headers)
    write = _post(client, owner, other_headers, ["s2"])

    assert read.status_code in (403, 404)
    assert write.status_code in (403, 404)
    with client.application.app_context():
        assert StoryFinish.query.filter_by(user_id=owner).count() == 1


def test_free_text_is_refused(client):
    uid = _user(client.application, "finish-user-3")
    headers = _headers(client.application, uid)

    for keys in (["has space"], ["<script>"], ["x" * 65], [""], [5], "story-a"):
        assert _post(client, uid, headers, keys).status_code == 400
    assert _post(client, uid, headers, ["ok"], child="bad id!").status_code == 400
    too_many = [f"k{i}" for i in range(101)]
    assert _post(client, uid, headers, too_many).status_code == 400
    with client.application.app_context():
        assert StoryFinish.query.filter_by(user_id=uid).count() == 0


def test_deleting_the_account_removes_the_record(client):
    uid = _user(client.application, "finish-user-4")
    _post(client, uid, _headers(client.application, uid), ["s1", "s2"], child="kid")

    with client.application.app_context():
        purge_user_data(db.session.get(User, uid))
        assert StoryFinish.query.filter_by(user_id=uid).count() == 0
