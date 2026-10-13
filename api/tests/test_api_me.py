from fastapi.testclient import TestClient


def test_new_account_defaults(client: TestClient) -> None:
    me = client.get("/me").json()
    assert (me["id"], me["default_weight_unit"], me["default_rest_after_exercise_s"]) == (
        "dev-user",
        "kg",
        30,
    )


def test_change_defaults(client: TestClient) -> None:
    me = client.patch("/me", json={"default_weight_unit": "lb", "default_lead_in_s": 3}).json()
    assert (me["default_weight_unit"], me["default_lead_in_s"]) == ("lb", 3)
    assert client.get("/me").json()["default_weight_unit"] == "lb"


def test_distance_default_is_km_or_mi(client: TestClient) -> None:
    assert client.patch("/me", json={"default_distance_unit": "m"}).status_code == 422
