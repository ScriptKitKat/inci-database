from __future__ import annotations

from types import SimpleNamespace
from unittest.mock import Mock

from submission_pipeline import matching


class Catalog:
    def __init__(self, match_rows, ingredient=None):
        self.match_rows = match_rows
        self.ingredient = ingredient if ingredient is not None else {"retired": False}

    def rpc(self, name, params):
        assert name == "match_ingredient"
        assert params["input"]
        rows = (
            self.match_rows.get(params["input"], [])
            if isinstance(self.match_rows, dict)
            else self.match_rows
        )
        return SimpleNamespace(execute=lambda: SimpleNamespace(data=rows))

    def table(self, name):
        assert name == "ingredients"
        query = SimpleNamespace()
        query.select = lambda *_: query
        query.eq = lambda *_: query
        query.single = lambda: query
        query.execute = lambda: SimpleNamespace(data=self.ingredient)
        return query


def test_remote_exact_match_is_synced_and_supersedes_local_fuzzy(monkeypatch):
    ingredient_id = "01c3c5a5-0c55-4b55-a241-ca833039563f"
    local = Catalog(
        [
            {
                "ingredient_id": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
                "match_type": "canonical_fuzzy",
                "confidence": 0.7,
            }
        ]
    )
    remote = Catalog(
        [
            {
                "ingredient_id": ingredient_id,
                "match_type": "canonical_exact",
                "confidence": 1.0,
            }
        ],
        {"id": ingredient_id, "inci_name": "GLYCERIN", "slug": "glycerin"},
    )
    synced = []
    monkeypatch.setattr(matching.db, "client", lambda: local)
    monkeypatch.setattr(matching, "remote_client", lambda: remote)
    monkeypatch.setattr(
        matching.db,
        "sync_remote_catalog_ingredient",
        lambda ingredient: synced.append(ingredient) or ingredient["id"],
    )

    result = matching.match_token("glycerin")

    assert str(result.ingredient_id) == ingredient_id
    assert result.match_type == "canonical_exact"
    assert result.confidence == 1.0
    assert synced == [{"id": ingredient_id, "inci_name": "GLYCERIN", "slug": "glycerin"}]


def test_remote_fuzzy_match_is_not_synced_or_automatically_selected(monkeypatch):
    local_id = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
    local = Catalog(
        [
            {
                "ingredient_id": local_id,
                "match_type": "canonical_fuzzy",
                "confidence": 0.7,
            }
        ]
    )
    remote = Catalog(
        [
            {
                "ingredient_id": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
                "match_type": "alias_fuzzy",
                "confidence": 0.9,
            }
        ]
    )
    monkeypatch.setattr(matching.db, "client", lambda: local)
    monkeypatch.setattr(matching, "remote_client", lambda: remote)
    sync_mock = Mock(side_effect=lambda ingredient: ingredient["id"])
    monkeypatch.setattr(matching.db, "sync_remote_catalog_ingredient", sync_mock)

    result = matching.match_token("glycern")

    assert str(result.ingredient_id) == local_id
    assert result.match_type == "canonical_fuzzy"
    sync_mock.assert_not_called()


def test_parenthetical_common_name_can_resolve_to_exact_remote_inci(monkeypatch):
    ingredient_id = "2ed67a3e-7ef0-4126-b05f-3ef756ca9444"
    token = "Ananas Sativus (Pineapple) Fruit Extract"
    canonical = "Ananas Sativus Fruit Extract"
    local = Catalog({token: [], canonical: []})
    remote = Catalog(
        {
            token: [
                {
                    "ingredient_id": ingredient_id,
                    "match_type": "canonical_fuzzy",
                    "confidence": 0.73,
                }
            ],
            canonical: [
                {
                    "ingredient_id": ingredient_id,
                    "match_type": "canonical_exact",
                    "confidence": 1.0,
                }
            ],
        },
        {"id": ingredient_id, "inci_name": "ANANAS SATIVUS FRUIT EXTRACT", "slug": "ananas"},
    )
    monkeypatch.setattr(matching.db, "client", lambda: local)
    monkeypatch.setattr(matching, "remote_client", lambda: remote)
    sync_mock = Mock(side_effect=lambda ingredient: ingredient["id"])
    monkeypatch.setattr(matching.db, "sync_remote_catalog_ingredient", sync_mock)

    result = matching.match_token(token)

    assert str(result.ingredient_id) == ingredient_id
    assert result.match_type == "canonical_exact"
    sync_mock.assert_called_once()


def test_no_rpc_rows_never_resolve_a_retired_catalog_token(monkeypatch):
    monkeypatch.setattr(matching.db, "client", lambda: Catalog([]))
    monkeypatch.setattr(matching, "remote_client", lambda: Catalog([]))
    sync = Mock()
    monkeypatch.setattr(matching.db, "sync_remote_catalog_ingredient", sync)
    assert matching.match_token("Retired Ingredient") is None
    sync.assert_not_called()


def test_remote_fallback_cannot_reactivate_a_locally_retired_ingredient(monkeypatch):
    ingredient_id = "01c3c5a5-0c55-4b55-a241-ca833039563f"
    local = Catalog([], {"retired": True})
    remote = Catalog(
        [{"ingredient_id": ingredient_id, "match_type": "canonical_exact", "confidence": 1}],
        {"id": ingredient_id, "inci_name": "Retired Ingredient", "slug": "retired"},
    )
    monkeypatch.setattr(matching.db, "client", lambda: local)
    monkeypatch.setattr(matching, "remote_client", lambda: remote)
    monkeypatch.setattr(matching.db, "sync_remote_catalog_ingredient", lambda _: ingredient_id)
    assert matching.match_token("Retired Ingredient") is None


def test_merged_canonical_name_uses_local_survivor_alias_without_remote_fallback(monkeypatch):
    survivor_id = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"
    local = Catalog(
        {"Old INCI Name": [
            {"ingredient_id": survivor_id, "match_type": "alias_exact", "confidence": 0.98}
        ]}
    )
    remote = Mock()
    monkeypatch.setattr(matching.db, "client", lambda: local)
    monkeypatch.setattr(matching, "remote_client", remote)
    sync = Mock()
    monkeypatch.setattr(matching.db, "sync_remote_catalog_ingredient", sync)

    result = matching.match_token("Old INCI Name")

    assert str(result.ingredient_id) == survivor_id
    assert result.match_type == "alias_exact"
    remote.assert_not_called()
    sync.assert_not_called()
