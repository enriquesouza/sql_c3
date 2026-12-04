module sql;

import std::collections::map;
import std::collections::list;

alias DriverRegistry = HashMap{String, Driver};

DriverRegistry* registry @private;

// Same drivers as `registry`, in registration order. The map has no iteration,
// and this list is what `deallocate_drivers` walks at shutdown.
List{Driver} registered @private;

<*
	Called from the driver implementation to be registered under `driver_id`.
	@param driver_id : "The id of the driver it wants to use"
	@param driver : "The driver object; it must conform to the Driver interface"
*>
fn void register_driver(String driver_id, Driver driver)
{
	if (registry == null)
	{
		registry = mem::new(DriverRegistry);
		registry.init(mem);
		registered.init(mem);
	}
	registry.set(driver_id, driver);
	registered.push(driver);
}

fn void deallocate_drivers() @finalizer @private
{
	if (registry == null) return;
	foreach (driver : registered)
	{
		driver.free();
	}
	registered.free();
	registry.free();
	mem::free(registry);
	registry = null;
}

<*
	Opens a connection to a database.
	@param driver_id : "The id of the driver to use: postgres, mysql or sqlite"
	@param connection_string : "The connection string as a URL"
	@return "The open connection"
	@return? UNKNOWN_DRIVER : "No driver is registered under `driver_id`"
	@return? CONNECTION_FAILURE : "The driver could not connect"
*>
fn Connection? open(String driver_id, String connection_string)
{
	if (registry == null) return UNKNOWN_DRIVER~;
	Driver? driver = registry.get(driver_id);
	if (catch err = driver)
	{
		return UNKNOWN_DRIVER~;
	}
	return driver.open(connection_string);
}
