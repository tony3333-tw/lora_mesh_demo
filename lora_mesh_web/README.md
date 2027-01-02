# lora_mesh_web

A web page that shows lora_mesh's nodes on a map and in a table: name, battery, position, when each
was last heard and by which bridge. It is made with [Yaws](https://github.com/erlyaws/yaws),
[htmx](https://htmx.org) and [Leaflet](https://leafletjs.com) (the map), in Erlang, with the same
page again in LFE.

```
lora_mesh --MQTT--> lmw_mqtt --records--> lmw_store (ETS)
                                              |
browser <---HTML--- Yaws <---ehtml--- .yaws pages: lmw_page (Erlang) or lmwl_page (LFE)
```

It is an MQTT client like `mte`: lora_mesh does not know about it, and it contains no GPL code.

## Run it

Needs Erlang/OTP 27+ and rebar3, a broker, and lora_mesh 0.4.0 or newer (or its demo) connected to
that broker. Yaws comes with the build; you do not have to install it.

```sh
cd lora_mesh_web
rebar3 shell
```

Then open <http://localhost:19000> for the page in Erlang, or <http://localhost:19000/lfe/> for the
page in LFE. They look the same and refresh themselves every 2 seconds. An open tab also
reloads itself, within 30 seconds, when the page's code has changed.

Settings (port, broker, prefix) are in `config/sys.config`.

**Only this computer can open the page.** It shows where people are, so it listens on 127.0.0.1.

## The map

Every node that has a position gets a pin, and the pins move when the nodes do. Erlang (or LFE)
makes a hidden list of the places in `live.yaws`; `priv/www/static/map.js`, the only JavaScript
written here, makes the pins the same as that list.

The map pictures come from OpenStreetMap over the internet. Without internet the pins are still
there, on an empty background. OpenStreetMap can see which area a browser looks at, but not the
nodes. Their [tile usage policy](https://operations.osmfoundation.org/policies/tiles/) allows light
use like this demo; for a product, use your own map pictures.

## The code

| Module | What |
|---|---|
| `include/lora_mesh_web.hrl` | the records, shared by Erlang and LFE: `#node{}`, `#place{}`, `#heard{}`, `#bridge{}`, `#server{}`, `#view{}` |
| `lmw_mqtt` | the MQTT client |
| `lmw_json` | MQTT messages → records; the only module that sees JSON maps |
| `lmw_store` | three ETS tables of records |
| `lmw_text` | values as text that is safe in HTML |
| `lmw_page`, `lmwl_page` | the page: functions from a `#view{}` to ehtml |
| `priv/www/*.yaws`, `priv/www/lfe/*.yaws` | what Yaws serves: one call to a page function each |
| `lmw_app`, `lmw_sup` | start everything, Yaws included |

The style is that of `wisun_store` in wisun_mesh_demo: records, `{ehtml, ...}`, short `.yaws`
pages, and LFE as Robert Virding writes it. The same table row in both languages:

```erlang
{tr, [],
 [{td, [], lmw_text:battery(Battery)},
  {td, [], lmw_text:place(Place)}]}
```

```lisp
`#(tr ()
   (#(td () ,(lmw_text:battery battery))
    #(td () ,(lmw_text:place place))))
```

A page is only a function, so you can try it in the shell, without a browser:

```erlang
1> lmw_page:live(lmw_store:view()).
```

## Tests

```sh
rebar3 eunit
```

They also check that Erlang and LFE give exactly the same page, and that Yaws serves it.

## Licence

MIT. In `priv/www/static`, `htmx.min.js` is htmx 2.0.11 (0BSD) and `leaflet.js` and `leaflet.css` are
Leaflet 1.9.4 (BSD-2-Clause); their licences are next to them.
