#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## IPSets version of Consumer
##
##
## CAUTION
##
## ipset command has a very unforgiving behaviour
## any command that fails will likely kill the pipe.
## -exists checks only behave cleanly in explicit
## circumstances (create must have identical params
## which is tricky since you might not know them or
## that changed behind your back).
## swap operations fail unless both q exist,
## add/del require a -exist almost always.
##
## current woraround. any items that might have
## this problem should be executed as individual
## commands, having closed/flushed any files/pipes,
## and any continuation should start new files/pipes.
##
 
package App::IPSetMgr::Consumer::IPSets;

$App::IPSetMgr::Consumer::IPSets::VERSION = '1.1';

use App::IPSetMgr::Consumer::base;
use base qw(App::IPSetMgr::Consumer::base);

#use Data::Dumper;
#$Data::Dumper::Indent = 1;
#$Data::Dumper::Sortkeys = 1;

#################################################################
#################################################################

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( {}, @_, {},
        {

        'type'          => 'ipset',
        'debug'         => 0,

        'maxsize'       => 65536,
        'expansion'     => 65536,
        'explicit_max'  => 0,

        '_fh'           => undef,

        # ipset names
        'setname_v4'    => undef,
        'setname_v6'    => undef,

        # live ipset names
        'liveset_v4'    => undef,
        'liveset_v6'    => undef,

        }
        );

    # we may already have v4/v6 setnames from db params
    # but set defaults if not present
    $self->setname_v4( $self->setname. '_4' )
        if ! $self->setname_v4;
    $self->setname_v6( $self->setname. '_6' )
        if ! $self->setname_v6;

    # initialise to non-temp q names
    $self->_prepare_live_names(0);

    $self->print( "new Consumer::IPSets ", $self->Dump )
        if $self->debug;
    return $self;
}

sub
_exists_q
{
    my $self = shift;
    return $self->debug ? ' -exist' : ' -exist -quiet';
}

sub
_set_flush
{
    my $self = shift;
    foreach(@_)
    {
        $self->_simple_set_cmd( "flush $_". $self->_exists_q() );
    }
}

sub
_set_destroy
{
    my $self = shift;
    foreach(@_)
    {
        $self->_simple_set_cmd( "destroy $_". $self->_exists_q() );
    }
}

sub
_simple_set_cmd
{
    my $self = shift;
    my $cmd = shift;
    $self->print( "_simple_set_cmd: $cmd\n" )
        if $self->verbose;
    if ($self->debug)
    {
        system( "ipset $cmd");
    }
    else
    {
        system( "ipset $cmd >/dev/null 2>/dev/null" );
    }
}

sub
_simple_ensure_set
{
    my $self = shift;
    my $setname = shift;
    my $family = shift;

    # This exists to ensure we can swap, but
    # there is a problem with the -exist
    # flag which requires you provide the exact
    # matching parameters, which we may not know
    # To avoid this killing the pipe, we run
    # this as a separate command

    my $cmd = join( ' ',
        'create',
        $setname,
        'hash:net family',
        ($family eq '4') ? 'inet':'inet6',
        '-exist' );
    $self->_simple_set_cmd( $cmd );
}

sub
_calculate_set_size
{
    my $self = shift;
    my $count = shift;
    my $expansion = shift || 65536;
    my $explicit_max = shift || 0;

    my ($e,$maxelem,$mod,$halfmod);


    if ( $explicit_max )
    {
        $maxelem = $self->explicit_max;
    }
    else
    {

        $mod     = 65536;
        $halfmod = 32768;

        # How much room to allow for expansion
        # 
        $e = $expansion;
        $e = $mod
            if $e < $mod;
        # and make it modulo $mod;
        $e = int($e / $mod) * $mod;

        if ( $count < $halfmod )
        {
            $maxelem = $mod;
        }
        else
        {
            $maxelem = ( (int($count / $mod) + 1 ) * $mod ) + $e;
        }
    }
    return $maxelem;
}

sub
_set_create
{
    my $self = shift;
    my $setname = shift;
    my $family = shift;
    my $maxelem = shift;

    my $cmd = join( ' ',
        'create',
        $setname,
        'hash:net family',
        ($family eq '4') ? 'inet':'inet6',
        'maxelem',
        $maxelem,
        #'-exist -quiet' );
        '-exist' );
    $self->_simple_set_cmd( $cmd );
}

sub
_set_swap
{
    my $self = shift;
    my $q1 = shift;
    my $q2 = shift;
    $self->_simple_set_cmd( join( ' ', 'swap', $q1, $q2 ) );
}

sub
_start
{
    my $self = shift;

    return $self->_fh
        if $self->_fh;

    my ($bulk,$cmd);

    # We make the distinction between a bulk operation and
    # a single (or limited set) op because the restore option
    # commits when the queue context changes so large operations
    # take effect after all the loading completes and allow for
    # less interference with intended q use.
    # with the '-' version a given input line is acted on immediately
    # which is preferred when streaming entries and allows the handle
    # to be kept open, rather than forcing context changes on the stream
    # or running a sub-command for every entry.
    $bulk = shift || 0;

    $cmd = $bulk ? '|ipset restore' : '|ipset - >/dev/null';

    $self->_fh( new IO::File( $cmd ) ) || $self->fail( "Failed to open $cmd - $!" );

    return $self->_fh;
}

sub
_apply_to_set
{
    my $self = shift;
    my $setname = shift;

    my ($v,$l,$ip);

    $v = $self->verbose;

    foreach $ip( @{$_[0]} )
    {
        $ip = $ip->{'ip_orig'}
            if ref($ip);
        $l = "add $setname $ip -exist";
        $self->print( $l )
            if $v;
        $self->_fh->print( $l. "\n" )
            || $self->fail( "Failed to output $l - $!" );
    }
    return 1;
}

sub
_finish_core
{
    my $self = shift;
    if ( $self->_fh )
    {
        $self->_fh->close;
        $self->_fh( undef );
    }
    return;
}

sub
_prepare_live_names
{
    my $self = shift;
    my $temp = shift ? '_new_'. $$ : '';
    $self->livename_v4( $self->setname_v4. $temp );
    $self->livename_v6( $self->setname_v6. $temp );
}



#################################################################
#################################################################
##
## override base class to provide required functionality

sub
current_sizes
{
    my $self = shift;
    my $counts = shift;
    $self->_count_4( $counts->{'4'} );
    $self->_count_6( $counts->{'6'} );
    $self->_count( $counts->{'4'} + $counts->{'6'} );
}

sub
prepare_load
{
    my $self = shift;
    my $counts = shift;

    my ($m4,$m6);

    $self->current_sizes( $counts )
        if $counts;
    $self->_prepare_live_names(1);

    # Create a control handle
    $self->_start( 1 );

    # create sets
    $self->_set_create( $self->livename_v4, '4', $m4 = $self->_calculate_set_size( $self->_count_4 ) );
    $self->_set_create( $self->livename_v6, '6', $m6 = $self->_calculate_set_size( $self->_count_6 ) );

    $self->maximum_sizes( { '4' => $m4, '6' => $m6 } );
}

sub
load_entries
{
    my $self = shift;
    my $family = shift;
    my $rows = shift;

    # perform bulk load of rows.
    # family should be '4' or '6'
    $self->_apply_to_set( ($family eq '4' ) ? $self->livename_v4 : $self->livename_v6, $rows );
}

sub
complete_load
{
    my $self = shift;
    # perform post load steps
    #
    my ($oset4,$oset6);

    # Remember temp q names for rename
    $oset4 = $self->livename_v4;
    $oset6 = $self->livename_v6;

    # and close the stream handle.
    $self->_finish_core;
    # All subsequent action is perform on individual handles

    # Reset to non-temp names
    $self->_prepare_live_names(0);

    # Need to ensure real queues exist for the swap operation
    $self->_simple_ensure_set( $self->livename_v4, '4' );
    $self->_simple_ensure_set( $self->livename_v6, '6' );

    # And swap
    $self->_set_swap( $oset4, $self->livename_v4 );
    $self->_set_swap( $oset6, $self->livename_v6 );

    # and now we kill the non-live ones.
    $self->_set_destroy( $oset4 );
    $self->_set_destroy( $oset6 );


}

sub
reload
{
    my $self = shift;

    my $post = shift || 0;

    # close any open fh in %pre
    $self->_finish_core
        if ! $post && $self->_fh;

    return;
}

sub
live_mode
{
    my $self = shift;
    my $enable = shift;

    $self->SUPER::live_mode( $enable);

    # prepare for live data
    # Reset to non-temp names

    # close any existing handle
    $self->_finish_core;
    if ($enable)
    {
        $self->_prepare_live_names(0);
        $self->_start( 0 );
    }
    return;
}

sub
live_entry
{
    my $self = shift;

    # Create a live control handle
    $self->_start( 0 )
        if ! $self->_fh;

    $self->apply_to_set( @_ );

    ## TODO: need to either count how many, return how many
    ## and/or run a min-left variable to know when to reload
}


1;


#################################################################
#################################################################

__END__

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
