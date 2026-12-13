module sql;

import std::collections::map;

alias DriverRegistry = HashMap{String, Driver};

DriverRegistry registry @private = map::ONHEAP{String, Driver};

<*
	Called from the driver implementation to be registered under `driver_id`.
	@param driver_id : "The id of the driver it wants to use; the registry copies the id"
	@param driver : "The driver object; it must conform to the Driver interface"
*>
fn void register_driver(String driver_id, Driver driver)
{
	registry.set(driver_id, driver);
}

fn void deallocate_drivers() @finalizer @private
{
	if (!registry.is_initialized())
	{
		return;
	}
	foreach (registry_entry : registry.iter())
	{
		registry_entry.value.free();
	}
	registry.free();
	registry = map::ONHEAP{String, Driver};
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
	Driver? driver = registry.get(driver_id);
	if (catch err = driver)
	{
		return UNKNOWN_DRIVER~;
	}
	return driver.open(connection_string);
}
